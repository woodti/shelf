import Foundation
import Network

/// 轻量本地 PicGo 协议兼容 HTTP 服务（严格仅监听 `127.0.0.1`），
/// 让 Obsidian Image Auto Upload、Typora 等编辑器零改动直接调用图床管家上传。
public final class PicGoCompatServer: @unchecked Sendable {
    public typealias UploadHandler = @Sendable ([URL]) async throws -> [String]

    private let port: UInt16
    private let handler: UploadHandler
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "app.shelf.mac.picgo-compat-server")

    public init(port: UInt16 = 36677, handler: @escaping UploadHandler) {
        self.port = port
        self.handler = handler
    }

    public func start() throws {
        stop()
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(
            host: NWEndpoint.Host("127.0.0.1"),
            port: NWEndpoint.Port(rawValue: port) ?? 36677
        )
        let listener = try NWListener(using: params)
        listener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection: connection)
        }
        listener.start(queue: queue)
        self.listener = listener
    }

    public func stop() {
        listener?.cancel()
        listener = nil
    }

    private func handle(connection: NWConnection) {
        connection.start(queue: queue)
        receiveHTTPRequest(on: connection, buffer: Data())
    }

    private func receiveHTTPRequest(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            var accumulated = buffer
            if let data {
                accumulated.append(data)
            }

            if let headerRange = accumulated.range(of: Data("\r\n\r\n".utf8)) {
                let headerData = accumulated[..<headerRange.lowerBound]
                let bodyStart = headerRange.upperBound
                let headerText = String(data: headerData, encoding: .utf8) ?? ""
                let contentLength = Self.extractContentLength(from: headerText)
                let currentBodyLength = accumulated.count - bodyStart

                if currentBodyLength >= contentLength || isComplete || error != nil {
                    let bodyData = Data(accumulated[bodyStart..<min(accumulated.count, bodyStart + max(contentLength, 0))])
                    self.processRequest(headerText: headerText, body: bodyData, connection: connection)
                    return
                }
            }

            if isComplete || error != nil || accumulated.count > 4 * 1024 * 1024 {
                self.sendJSON(status: 400, payload: ["success": false, "message": "Invalid HTTP request"], over: connection)
                return
            }

            self.receiveHTTPRequest(on: connection, buffer: accumulated)
        }
    }

    private func processRequest(headerText: String, body: Data, connection: NWConnection) {
        let firstLine = headerText.components(separatedBy: "\r\n").first ?? ""
        let parts = firstLine.split(separator: " ")
        let method = parts.first.map(String.init) ?? ""
        let path = parts.dropFirst().first.map(String.init) ?? ""

        if method == "GET" && (path == "/" || path == "/health") {
            sendJSON(status: 200, payload: ["success": true, "app": "Shelf"], over: connection)
            return
        }

        guard method == "POST" && path.hasPrefix("/upload") else {
            sendJSON(status: 404, payload: ["success": false, "message": "Use POST /upload"], over: connection)
            return
        }

        var fileURLs: [URL] = []
        if !body.isEmpty,
           let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
           let list = obj["list"] as? [String]
        {
            fileURLs = list.map { URL(fileURLWithPath: $0) }
        }

        let handler = self.handler
        Task {
            do {
                let urls = try await handler(fileURLs)
                self.sendJSON(status: 200, payload: ["success": true, "result": urls], over: connection)
            } catch {
                self.sendJSON(
                    status: 500,
                    payload: ["success": false, "message": error.localizedDescription],
                    over: connection
                )
            }
        }
    }

    private func sendJSON(status: Int, payload: [String: Any], over connection: NWConnection) {
        let bodyData = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{\"success\":false}".utf8)
        let reason = status == 200 ? "OK" : (status == 404 ? "Not Found" : "Error")
        let header = """
        HTTP/1.1 \(status) \(reason)\r
        Content-Type: application/json; charset=utf-8\r
        Content-Length: \(bodyData.count)\r
        Connection: close\r
        \r

        """
        var response = Data(header.utf8)
        response.append(bodyData)
        connection.send(content: response, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private static func extractContentLength(from headerText: String) -> Int {
        for line in headerText.components(separatedBy: "\r\n") {
            if line.lowercased().hasPrefix("content-length:") {
                let value = line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)
                return Int(value) ?? 0
            }
        }
        return 0
    }
}
