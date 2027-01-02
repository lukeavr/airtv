import Foundation

/// Speaks WebSocket over its input and output, so that `codec.mjs` can connect it to a real server. It sends every message back.
@main
struct CodecCheck {
    static func main() {
        var codec = WebSocketCodec()
        let output = FileHandle.standardOutput
        output.write(WebSocketCodec.request(host: "localhost", port: 1, path: "/v1"))
        while true {
            let data = FileHandle.standardInput.availableData
            if data.isEmpty { return }
            for event in codec.receive(data) {
                switch event {
                case .message(let data): output.write(WebSocketCodec.frame(.text, data))
                case .ping(let data): output.write(WebSocketCodec.frame(.pong, data))
                case .close, .failed: return
                case .open, .pong: break
                }
            }
        }
    }
}
