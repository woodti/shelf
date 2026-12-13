import Foundation
import Testing
@testable import ShelfCore

private final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) static var handler: (@Sendable (URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let currentHandler = Self.lock.withLock { Self.handler }
        guard let currentHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.unknown))
            return
        }
        do {
            let (response, data) = try currentHandler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    static func setHandler(_ newHandler: (@Sendable (URLRequest) throws -> (HTTPURLResponse, Data))?) {
        lock.withLock { handler = newHandler }
    }
}

@Suite("AliyunOSSClient & PicGoCompatServer Integration Tests", .serialized)
struct ClientAndServerIntegrationTests {
    private func makeStubSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: cfg)
    }

    private var demoProfile: OSSProfile {
        OSSProfile(
            name: "Web CDN",
            region: "cn-hangzhou",
            bucket: "web-assets",
            accessKeyID: "LTAI5tTestAK",
            customDomain: "https://cdn.example.com",
            basePath: "site",
            cacheControl: "public, max-age=31536000, immutable"
        )
    }

    private var demoCreds: OSSCredentials {
        OSSCredentials(accessKeyID: "LTAI5tTestAK", accessKeySecret: "TestSecretValue123456")
    }

    @Test("AliyunOSSClient PUT Object sends V4 signed headers, Cache-Control, and returns CDN URL")
    func putObjectHTTPVerification() async throws {
        let captured = LockedBox<URLRequest?>(nil)
        StubURLProtocol.setHandler { req in
            captured.set(req)
            let resp = HTTPURLResponse(
                url: req.url!,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["ETag": "\"abc123etag\""]
            )!
            return (resp, Data())
        }
        defer { StubURLProtocol.setHandler(nil) }

        let client = AliyunOSSClient(session: makeStubSession())
        let result = try await client.putObject(
            profile: demoProfile,
            credentials: demoCreds,
            key: "site/2026/hero.avif",
            data: Data("fake-avif".utf8),
            contentType: "image/avif"
        )

        #expect(result.objectKey == "site/2026/hero.avif")
        #expect(result.eTag == "abc123etag")
        #expect(result.publicURL == "https://cdn.example.com/site/2026/hero.avif")

        let req = try #require(captured.get())
        #expect(req.httpMethod == "PUT")
        #expect(req.url?.absoluteString == "https://web-assets.oss-cn-hangzhou.aliyuncs.com/site/2026/hero.avif")
        #expect(req.value(forHTTPHeaderField: "Authorization")?.hasPrefix("OSS4-HMAC-SHA256 Credential=LTAI5tTestAK/") == true)
        #expect(req.value(forHTTPHeaderField: "x-oss-content-sha256") == "UNSIGNED-PAYLOAD")
        #expect(req.value(forHTTPHeaderField: "Content-Type") == "image/avif")
        #expect(req.value(forHTTPHeaderField: "Cache-Control") == "public, max-age=31536000, immutable")
    }

    @Test("AliyunOSSClient CopyObject sets x-oss-copy-source and surfaces OSS XML errors")
    func copyAndErrorHandling() async throws {
        let capturedCopy = LockedBox<URLRequest?>(nil)
        StubURLProtocol.setHandler { req in
            capturedCopy.set(req)
            let xml = """
            <Error>
              <Code>AccessDenied</Code>
              <Message>Access denied by bucket policy.</Message>
              <RequestId>REQ-999</RequestId>
              <HostId>web-assets.oss-cn-hangzhou.aliyuncs.com</HostId>
            </Error>
            """
            let resp = HTTPURLResponse(url: req.url!, statusCode: 403, httpVersion: "HTTP/1.1", headerFields: nil)!
            return (resp, Data(xml.utf8))
        }
        defer { StubURLProtocol.setHandler(nil) }

        let client = AliyunOSSClient(session: makeStubSession())
        do {
            try await client.copyObject(
                profile: demoProfile,
                credentials: demoCreds,
                sourceKey: "site/old name.png",
                destinationKey: "site/new.png"
            )
            Issue.record("Expected HTTP 403 error")
        } catch let error as OSSClientError {
            guard case .httpError(let status, let serverErr, _) = error else {
                Issue.record("Unexpected error case: \(error)")
                return
            }
            #expect(status == 403)
            #expect(serverErr?.code == "AccessDenied")
            #expect(serverErr?.requestID == "REQ-999")
        }

        let req = try #require(capturedCopy.get())
        #expect(req.value(forHTTPHeaderField: "x-oss-copy-source") == "/web-assets/site/old%20name.png")
    }

    @Test("PicGoCompatServer responds to localhost GET /health and POST /upload")
    func picgoCompatServerLiveLoopback() async throws {
        let port: UInt16 = 38765
        let server = PicGoCompatServer(port: port) { urls in
            urls.map { "https://cdn.example.com/uploaded/\($0.lastPathComponent)" }
        }
        try server.start()
        defer { server.stop() }

        // 给 NWListener 短暂时间完成端口绑定
        try await Task.sleep(for: .milliseconds(150))

        let session = URLSession(configuration: .ephemeral)

        // 1. Health check
        let (healthData, healthResp) = try await session.data(from: URL(string: "http://127.0.0.1:\(port)/health")!)
        let healthHTTP = try #require(healthResp as? HTTPURLResponse)
        #expect(healthHTTP.statusCode == 200)
        let healthObj = try #require(JSONSerialization.jsonObject(with: healthData) as? [String: Any])
        #expect(healthObj["app"] as? String == "Shelf")

        // 2. PicGo POST /upload protocol
        var postReq = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/upload")!)
        postReq.httpMethod = "POST"
        postReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        postReq.httpBody = try JSONSerialization.data(withJSONObject: [
            "list": ["/tmp/demo-shot.png", "/tmp/hero.avif"],
        ])

        let (uploadData, uploadResp) = try await session.data(for: postReq)
        let uploadHTTP = try #require(uploadResp as? HTTPURLResponse)
        #expect(uploadHTTP.statusCode == 200)
        let uploadObj = try #require(JSONSerialization.jsonObject(with: uploadData) as? [String: Any])
        #expect(uploadObj["success"] as? Bool == true)
        #expect(uploadObj["result"] as? [String] == [
            "https://cdn.example.com/uploaded/demo-shot.png",
            "https://cdn.example.com/uploaded/hero.avif",
        ])
    }
}

private final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T

    init(_ value: T) {
        self.value = value
    }

    func get() -> T {
        lock.withLock { value }
    }

    func set(_ newValue: T) {
        lock.withLock { value = newValue }
    }
}
