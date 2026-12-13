import Foundation

public struct OSSPutResult: Sendable, Equatable {
    public let objectKey: String
    public let eTag: String?
    public let publicURL: String

    public init(objectKey: String, eTag: String?, publicURL: String) {
        self.objectKey = objectKey
        self.eTag = eTag
        self.publicURL = publicURL
    }
}

public struct OSSObjectMetadata: Sendable, Equatable {
    public let contentLength: Int
    public let contentType: String?
    public let eTag: String?
    public let lastModified: String?

    public init(contentLength: Int, contentType: String?, eTag: String?, lastModified: String?) {
        self.contentLength = contentLength
        self.contentType = contentType
        self.eTag = eTag
        self.lastModified = lastModified
    }
}

public enum OSSClientError: Error, LocalizedError, Sendable {
    case incompleteConfiguration(String)
    case invalidURL(String)
    case httpError(statusCode: Int, serverError: OSSServerErrorInfo?, bodySnippet: String)
    case networkError(String)

    public var errorDescription: String? {
        switch self {
        case .incompleteConfiguration(let detail):
            return "阿里云 OSS 配置不完整：\(detail)"
        case .invalidURL(let url):
            return "无效的请求地址：\(url)"
        case .httpError(let statusCode, let serverError, let bodySnippet):
            if let err = serverError {
                return "阿里云 OSS 返回错误（HTTP \(statusCode) · \(err.code)）：\(err.message)"
            }
            return "阿里云 OSS 请求失败（HTTP \(statusCode)）：\(bodySnippet)"
        case .networkError(let detail):
            return "网络请求异常：\(detail)"
        }
    }
}

/// 阿里云 OSS 客户端协议（便于单测注入 Mock 实现）。
public protocol OSSClientProtocol: Sendable {
    func testConnection(profile: OSSProfile, credentials: OSSCredentials) async throws
    func putObject(
        profile: OSSProfile,
        credentials: OSSCredentials,
        key: String,
        data: Data,
        contentType: String,
        cacheControl: String?
    ) async throws -> OSSPutResult
    func listObjects(
        profile: OSSProfile,
        credentials: OSSCredentials,
        prefix: String,
        delimiter: String,
        maxKeys: Int,
        continuationToken: String?
    ) async throws -> CloudListResult
    func headObject(
        profile: OSSProfile,
        credentials: OSSCredentials,
        key: String
    ) async throws -> OSSObjectMetadata
    func deleteObject(
        profile: OSSProfile,
        credentials: OSSCredentials,
        key: String
    ) async throws
    func deleteObjects(
        profile: OSSProfile,
        credentials: OSSCredentials,
        keys: [String]
    ) async throws
    func copyObject(
        profile: OSSProfile,
        credentials: OSSCredentials,
        sourceKey: String,
        destinationKey: String
    ) async throws
    func createFolder(
        profile: OSSProfile,
        credentials: OSSCredentials,
        folderKey: String
    ) async throws
    func presignedGetURL(
        profile: OSSProfile,
        credentials: OSSCredentials,
        key: String,
        expiresIn: Int,
        process: OSSImageProcess
    ) -> URL?
}

/// 纯 Swift 原生阿里云 OSS 客户端（基于 `URLSession` + `OSSSignatureV4`）。
public struct AliyunOSSClient: OSSClientProtocol, Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func testConnection(profile: OSSProfile, credentials: OSSCredentials) async throws {
        _ = try await listObjects(
            profile: profile,
            credentials: credentials,
            prefix: "",
            delimiter: "/",
            maxKeys: 1,
            continuationToken: nil
        )
    }

    public func putObject(
        profile: OSSProfile,
        credentials: OSSCredentials,
        key: String,
        data: Data,
        contentType: String,
        cacheControl: String? = nil
    ) async throws -> OSSPutResult {
        try validate(profile: profile, credentials: credentials)
        let cleanKey = key.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !cleanKey.isEmpty else {
            throw OSSClientError.incompleteConfiguration("对象路径不能为空")
        }

        var extraHeaders: [String: String] = [
            "Content-Type": contentType,
        ]
        if let cc = cacheControl ?? (profile.cacheControl.isEmpty ? nil : profile.cacheControl) {
            extraHeaders["Cache-Control"] = cc
        }

        let request = try buildSignedRequest(
            method: "PUT",
            profile: profile,
            credentials: credentials,
            objectKey: cleanKey,
            queryItems: [],
            headers: extraHeaders,
            body: data
        )

        let (respData, response) = try await execute(request)
        try ensureSuccess(response: response, data: respData)

        let eTag = (response as? HTTPURLResponse)?
            .value(forHTTPHeaderField: "ETag")?
            .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        let publicURL = profile.publicURL(for: cleanKey)?.absoluteString
            ?? "\(profile.scheme)://\(profile.apiHost)/\(OSSProfile.encodeObjectKeyForURLPath(cleanKey))"

        return OSSPutResult(objectKey: cleanKey, eTag: eTag, publicURL: publicURL)
    }

    public func listObjects(
        profile: OSSProfile,
        credentials: OSSCredentials,
        prefix: String = "",
        delimiter: String = "/",
        maxKeys: Int = 100,
        continuationToken: String? = nil
    ) async throws -> CloudListResult {
        try validate(profile: profile, credentials: credentials)
        var queryItems = [
            URLQueryItem(name: "list-type", value: "2"),
            URLQueryItem(name: "max-keys", value: String(min(max(maxKeys, 1), 1000))),
        ]
        if !prefix.isEmpty {
            queryItems.append(URLQueryItem(name: "prefix", value: prefix))
        }
        if !delimiter.isEmpty {
            queryItems.append(URLQueryItem(name: "delimiter", value: delimiter))
        }
        if let token = continuationToken, !token.isEmpty {
            queryItems.append(URLQueryItem(name: "continuation-token", value: token))
        }

        let request = try buildSignedRequest(
            method: "GET",
            profile: profile,
            credentials: credentials,
            objectKey: nil,
            queryItems: queryItems,
            headers: [:],
            body: nil
        )

        let (respData, response) = try await execute(request)
        try ensureSuccess(response: response, data: respData)
        return OSSXMLParser.parseListObjectsV2(data: respData, requestedPrefix: prefix)
    }

    public func headObject(
        profile: OSSProfile,
        credentials: OSSCredentials,
        key: String
    ) async throws -> OSSObjectMetadata {
        try validate(profile: profile, credentials: credentials)
        let cleanKey = key.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let request = try buildSignedRequest(
            method: "HEAD",
            profile: profile,
            credentials: credentials,
            objectKey: cleanKey,
            queryItems: [],
            headers: [:],
            body: nil
        )
        let (respData, response) = try await execute(request)
        try ensureSuccess(response: response, data: respData)
        let http = response as? HTTPURLResponse
        let length = Int(http?.value(forHTTPHeaderField: "Content-Length") ?? "0") ?? 0
        return OSSObjectMetadata(
            contentLength: length,
            contentType: http?.value(forHTTPHeaderField: "Content-Type"),
            eTag: http?.value(forHTTPHeaderField: "ETag")?.trimmingCharacters(in: CharacterSet(charactersIn: "\"")),
            lastModified: http?.value(forHTTPHeaderField: "Last-Modified")
        )
    }

    public func deleteObject(
        profile: OSSProfile,
        credentials: OSSCredentials,
        key: String
    ) async throws {
        try validate(profile: profile, credentials: credentials)
        let cleanKey = key.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let request = try buildSignedRequest(
            method: "DELETE",
            profile: profile,
            credentials: credentials,
            objectKey: cleanKey,
            queryItems: [],
            headers: [:],
            body: nil
        )
        let (respData, response) = try await execute(request)
        try ensureSuccess(response: response, data: respData)
    }

    public func deleteObjects(
        profile: OSSProfile,
        credentials: OSSCredentials,
        keys: [String]
    ) async throws {
        guard !keys.isEmpty else { return }
        if keys.count == 1, let first = keys.first {
            try await deleteObject(profile: profile, credentials: credentials, key: first)
            return
        }
        try validate(profile: profile, credentials: credentials)
        let xmlData = OSSXMLParser.buildDeleteMultipleXML(keys: keys)
        let md5 = OSSSignatureV4.contentMD5Base64(xmlData)
        let request = try buildSignedRequest(
            method: "POST",
            profile: profile,
            credentials: credentials,
            objectKey: nil,
            queryItems: [URLQueryItem(name: "delete", value: "")],
            headers: [
                "Content-Type": "application/xml",
                "Content-MD5": md5,
            ],
            body: xmlData
        )
        let (respData, response) = try await execute(request)
        try ensureSuccess(response: response, data: respData)
    }

    public func copyObject(
        profile: OSSProfile,
        credentials: OSSCredentials,
        sourceKey: String,
        destinationKey: String
    ) async throws {
        try validate(profile: profile, credentials: credentials)
        let cleanSrc = sourceKey.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let cleanDst = destinationKey.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let encodedCopySource = "/\(OSSSignatureV4.rfc3986Encode(profile.bucket))/\(OSSProfile.encodeObjectKeyForURLPath(cleanSrc))"
        let request = try buildSignedRequest(
            method: "PUT",
            profile: profile,
            credentials: credentials,
            objectKey: cleanDst,
            queryItems: [],
            headers: [
                "x-oss-copy-source": encodedCopySource,
            ],
            body: nil
        )
        let (respData, response) = try await execute(request)
        try ensureSuccess(response: response, data: respData)
    }

    public func createFolder(
        profile: OSSProfile,
        credentials: OSSCredentials,
        folderKey: String
    ) async throws {
        try validate(profile: profile, credentials: credentials)
        var clean = folderKey.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !clean.isEmpty else { return }
        clean += "/"
        let request = try buildSignedRequest(
            method: "PUT",
            profile: profile,
            credentials: credentials,
            objectKey: clean,
            queryItems: [],
            headers: [
                "Content-Type": "application/octet-stream",
            ],
            body: Data()
        )
        let (respData, response) = try await execute(request)
        try ensureSuccess(response: response, data: respData)
    }

    public func presignedGetURL(
        profile: OSSProfile,
        credentials: OSSCredentials,
        key: String,
        expiresIn: Int = 3600,
        process: OSSImageProcess = .none
    ) -> URL? {
        var extraQuery: [URLQueryItem] = []
        if let proc = process.queryValue {
            extraQuery.append(URLQueryItem(name: "x-oss-process", value: proc))
        }
        return OSSSignatureV4.presignedURL(
            method: "GET",
            profile: profile,
            objectKey: key,
            credentials: credentials,
            expiresIn: expiresIn,
            extraQueryItems: extraQuery
        )
    }

    // MARK: - Request Builder

    private func validate(profile: OSSProfile, credentials: OSSCredentials) throws {
        if profile.bucket.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw OSSClientError.incompleteConfiguration("未填写 Bucket 名称")
        }
        if profile.normalizedRegion.isEmpty {
            throw OSSClientError.incompleteConfiguration("未选择地域（Region）")
        }
        if !credentials.isComplete {
            throw OSSClientError.incompleteConfiguration("未填写 AccessKey ID 或 AccessKey Secret")
        }
    }

    public func buildSignedRequest(
        method: String,
        profile: OSSProfile,
        credentials: OSSCredentials,
        objectKey: String?,
        queryItems: [URLQueryItem],
        headers: [String: String],
        body: Data?,
        date: Date = Date()
    ) throws -> URLRequest {
        let host = profile.apiHost
        let pathPart: String
        if let objectKey, !objectKey.isEmpty {
            pathPart = "/" + OSSProfile.encodeObjectKeyForURLPath(objectKey)
        } else {
            pathPart = "/"
        }

        let canonicalQuery = OSSSignatureV4.buildCanonicalQueryString(queryItems)
        let urlString = canonicalQuery.isEmpty
            ? "\(profile.scheme)://\(host)\(pathPart)"
            : "\(profile.scheme)://\(host)\(pathPart)?\(canonicalQuery)"

        guard let url = URL(string: urlString) else {
            throw OSSClientError.invalidURL(urlString)
        }

        let signed = OSSSignatureV4.signHeaders(
            method: method,
            bucket: profile.bucket,
            objectKey: objectKey,
            region: profile.normalizedRegion,
            host: host,
            queryItems: queryItems,
            headers: headers,
            payloadHash: OSSSignatureV4.unsignedPayload,
            credentials: credentials,
            date: date
        )

        var request = URLRequest(url: url)
        request.httpMethod = method.uppercased()
        request.timeoutInterval = 60
        request.setValue(host, forHTTPHeaderField: "Host")
        request.setValue(signed.ossDate, forHTTPHeaderField: "x-oss-date")
        request.setValue(signed.contentSHA256, forHTTPHeaderField: "x-oss-content-sha256")
        request.setValue(signed.authorizationHeader, forHTTPHeaderField: "Authorization")
        if let token = credentials.securityToken, !token.isEmpty {
            request.setValue(token, forHTTPHeaderField: "x-oss-security-token")
        }
        for (k, v) in headers {
            request.setValue(v, forHTTPHeaderField: k)
        }
        request.httpBody = body
        return request
    }

    private func execute(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch {
            throw OSSClientError.networkError(error.localizedDescription)
        }
    }

    private func ensureSuccess(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw OSSClientError.networkError("无效的 HTTP 响应")
        }
        guard (200..<300).contains(http.statusCode) else {
            let parsed = OSSXMLParser.parseError(data: data)
            let snippet = String(data: data.prefix(300), encoding: .utf8) ?? ""
            throw OSSClientError.httpError(
                statusCode: http.statusCode,
                serverError: parsed,
                bodySnippet: snippet
            )
        }
    }
}
