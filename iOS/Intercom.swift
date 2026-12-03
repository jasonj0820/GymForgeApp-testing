import AVFoundation
import Network
import SwiftUI
import UIKit
import WebRTC

// Intercom: call the Door Chime wall tablet from anywhere over Tailscale. Audio only.
// The tablet runs a small relay (Door Chime's intercom.py) at ws://<tablet>:8765/call?pin=…
// It answers "ringing", then "answered" (or declined / noanswer / busy / badpin), and after
// that passes WebRTC offer / answer / candidate messages between this phone and the tablet.

/// One call at a time, shared so a call survives the sheet closing.
final class IntercomCall: NSObject, ObservableObject {
    static let shared = IntercomCall()

    enum Phase: Equatable {
        case idle, calling, ringing, joining
        case connected(since: Date)
        case ended(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published var muted = false { didSet { audioTrack?.isEnabled = !muted } }
    @Published var speaker = false { didSet { if pc != nil { routeAudio() } } }

    var inCall: Bool {
        switch phase {
        case .calling, .ringing, .joining, .connected: return true
        default: return false
        }
    }

    private var socket: NWConnection?
    private var pc: RTCPeerConnection?
    private var audioTrack: RTCAudioTrack?
    private var earlyCandidates: [RTCIceCandidate] = []

    private static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        return RTCPeerConnectionFactory()
    }()

    // MARK: Calling

    func call(host: String, pin: String) {
        guard !inCall else { return }
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            dial(host: host, pin: pin)
        case .denied:
            phase = .ended("Turn on Microphone for Splitday in Settings to call.")
        default:
            AVAudioApplication.requestRecordPermission { granted in
                DispatchQueue.main.async {
                    if granted { self.dial(host: host, pin: pin) } else { self.phase = .ended("Microphone access is needed to call.") }
                }
            }
        }
    }

    func hangUp() {
        finish("Call ended")
    }

    private func dial(host: String, pin: String) {
        var url = URLComponents()
        url.scheme = "ws"
        url.host = host.trimmingCharacters(in: .whitespaces)
        url.port = 8765
        url.path = "/call"
        url.queryItems = [URLQueryItem(name: "pin", value: pin)]
        guard url.host?.isEmpty == false, let target = url.url else {
            phase = .ended("Enter the tablet's address first.")
            return
        }
        muted = false
        speaker = false
        phase = .calling

        // Network framework rather than URLSession: plain ws:// to the tablet is fine inside Tailscale.
        let params = NWParameters.tcp
        let ws = NWProtocolWebSocket.Options()
        ws.autoReplyPing = true
        params.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)
        let conn = NWConnection(to: .url(target), using: params)
        socket = conn
        conn.stateUpdateHandler = { [weak self] state in
            guard let self, self.socket === conn else { return }
            switch state {
            case .failed, .waiting: self.finish("Tablet unreachable. Is Tailscale on, and the tablet awake?")
            default: break
            }
        }
        conn.start(queue: .main)
        receive(on: conn)
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            if let self, self.socket === conn, self.phase == .calling {
                self.finish("Tablet unreachable. Is Tailscale on, and the tablet awake?")
            }
        }
    }

    private func receive(on conn: NWConnection) {
        conn.receiveMessage { [weak self] data, context, _, error in
            guard let self, self.socket === conn else { return }
            if let data, let msg = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                self.handle(msg)
            }
            guard self.socket === conn else { return } // handle() may have ended the call
            let meta = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
            if error != nil || meta?.opcode == .close {
                self.finish("Call ended")
            } else {
                self.receive(on: conn)
            }
        }
    }

    private func handle(_ msg: [String: Any]) {
        switch msg["type"] as? String {
        case "ringing":
            phase = .ringing
        case "answered":
            phase = .joining
            startAudio()
        case "answer":
            guard let sdp = msg["sdp"] as? String else { return }
            pc?.setRemoteDescription(RTCSessionDescription(type: .answer, sdp: sdp)) { [weak self] _ in
                DispatchQueue.main.async { self?.addEarlyCandidates() }
            }
        case "candidate":
            guard let sdp = msg["candidate"] as? String else { return }
            let candidate = RTCIceCandidate(sdp: sdp, sdpMLineIndex: Int32(msg["sdpMLineIndex"] as? Int ?? 0), sdpMid: msg["sdpMid"] as? String)
            if pc?.remoteDescription == nil {
                earlyCandidates.append(candidate)
            } else {
                pc?.add(candidate) { _ in }
            }
        case "declined": finish("Declined")
        case "noanswer": finish("No answer")
        case "busy": finish("The tablet is already on a call.")
        case "badpin": finish("Wrong PIN. Check it matches the one on the tablet.")
        case "bye": finish("Call ended")
        default: break
        }
    }

    private func send(_ msg: [String: Any]) {
        guard let socket, let data = try? JSONSerialization.data(withJSONObject: msg) else { return }
        let context = NWConnection.ContentContext(identifier: "message", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
        socket.send(content: data, contentContext: context, isComplete: true, completion: .idempotent)
    }

    private func finish(_ reason: String) {
        socket?.cancel() // the relay sees the socket close and stops the tablet ringing / ends its call
        socket = nil
        pc?.close()
        pc = nil
        audioTrack = nil
        earlyCandidates = []
        UIDevice.current.isProximityMonitoringEnabled = false
        let session = RTCAudioSession.sharedInstance()
        session.lockForConfiguration()
        try? session.setActive(false)
        session.unlockForConfiguration()
        phase = .ended(reason)
    }

    // MARK: Audio

    private func startAudio() {
        let session = RTCAudioSession.sharedInstance()
        session.lockForConfiguration()
        try? session.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetooth])
        try? session.setActive(true)
        session.unlockForConfiguration()
        routeAudio()

        let config = RTCConfiguration()
        config.sdpSemantics = .unifiedPlan
        config.continualGatheringPolicy = .gatherContinually
        config.iceServers = [RTCIceServer(urlStrings: ["stun:stun.l.google.com:19302"])]
        let none = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        guard let pc = Self.factory.peerConnection(with: config, constraints: none, delegate: self) else {
            finish("Couldn't start the call audio.")
            return
        }
        self.pc = pc
        let track = Self.factory.audioTrack(with: Self.factory.audioSource(with: none), trackId: "mic")
        track.isEnabled = !muted
        pc.add(track, streamIds: ["call"])
        audioTrack = track

        let wantAudio = RTCMediaConstraints(mandatoryConstraints: ["OfferToReceiveAudio": "true"], optionalConstraints: nil)
        pc.offer(for: wantAudio) { [weak self] offer, _ in
            guard let offer else {
                DispatchQueue.main.async { self?.finish("Couldn't start the call audio.") }
                return
            }
            pc.setLocalDescription(offer) { _ in
                DispatchQueue.main.async { self?.send(["type": "offer", "sdp": offer.sdp]) }
            }
        }
    }

    private func addEarlyCandidates() {
        earlyCandidates.forEach { pc?.add($0) { _ in } }
        earlyCandidates = []
    }

    private func routeAudio() {
        let session = RTCAudioSession.sharedInstance()
        session.lockForConfiguration()
        try? session.overrideOutputAudioPort(speaker ? .speaker : .none)
        session.unlockForConfiguration()
        // Like a phone call: the screen turns off at your ear, unless you're on speaker.
        UIDevice.current.isProximityMonitoringEnabled = !speaker
    }
}

extension IntercomCall: RTCPeerConnectionDelegate {
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.pc === peerConnection else { return }
            switch newState {
            case .connected, .completed:
                if case .connected = self.phase {} else { self.phase = .connected(since: Date()) }
            case .failed:
                self.finish("Couldn't connect the audio.")
            default:
                break
            }
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        DispatchQueue.main.async { [weak self] in
            self?.send(["type": "candidate", "candidate": candidate.sdp, "sdpMid": candidate.sdpMid ?? "0", "sdpMLineIndex": Int(candidate.sdpMLineIndex)])
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
}

// MARK: - Screens

/// Top-left phone button that opens the intercom.
struct IntercomButton: View {
    @ObservedObject private var call = IntercomCall.shared
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            Label("Call home tablet", systemImage: call.inCall ? "phone.connection.fill" : "phone.fill")
                .labelStyle(.iconOnly)
        }
        .tint(call.inCall ? .green : nil)
        .sheet(isPresented: $open) { IntercomView() }
    }
}

struct IntercomView: View {
    @ObservedObject private var call = IntercomCall.shared
    @AppStorage("intercom.host") private var host = ""
    @AppStorage("intercom.pin") private var pin = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Spacer()
                Image(systemName: "house.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(.tint)
                Text("Home tablet").font(.largeTitle.bold())
                Text(status)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                if case .connected(let since) = call.phase {
                    Text(since, style: .timer).font(.title2.monospacedDigit())
                }
                Spacer()
                if call.inCall {
                    HStack(spacing: 44) {
                        CallButton(symbol: call.muted ? "mic.slash.fill" : "mic.fill", title: call.muted ? "Unmute" : "Mute",
                                   color: .gray, highlighted: call.muted) { call.muted.toggle() }
                        CallButton(symbol: "speaker.wave.2.fill", title: "Speaker",
                                   color: .gray, highlighted: call.speaker) { call.speaker.toggle() }
                    }
                    CallButton(symbol: "phone.down.fill", title: "End", color: .red) { call.hangUp() }
                } else {
                    CallButton(symbol: "phone.fill", title: "Call", color: .green) { call.call(host: host, pin: pin) }
                        .disabled(host.isEmpty || pin.isEmpty)
                    DisclosureGroup("Tablet settings") {
                        TextField("Tailscale name or 100.x.x.x address", text: $host)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                        SecureField("PIN (same as on the tablet)", text: $pin)
                            .keyboardType(.numberPad)
                    }
                    .textFieldStyle(.roundedBorder)
                    .padding(.top)
                }
            }
            .padding(24)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }.disabled(call.inCall)
                }
            }
        }
        .interactiveDismissDisabled(call.inCall)
    }

    private var status: String {
        switch call.phase {
        case .idle: return host.isEmpty || pin.isEmpty ? "Add the tablet's address and PIN below." : "Ready to call"
        case .calling: return "Calling…"
        case .ringing: return "Ringing…"
        case .joining: return "Connecting…"
        case .connected: return "Connected"
        case .ended(let reason): return reason
        }
    }
}

/// Round phone-style button with a caption.
private struct CallButton: View {
    let symbol: String
    let title: String
    let color: Color
    var highlighted = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(highlighted ? Color.black : Color.white)
                    .frame(width: 76, height: 76)
                    .background(highlighted ? Color.white : color, in: Circle())
                Text(title).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
    }
}
