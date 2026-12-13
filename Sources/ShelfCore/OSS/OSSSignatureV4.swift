import CryptoKit
import Foundation

/// 阿里云 OSS Signature Version 4 (`OSS4-HMAC-SHA256`) 纯 Swift 签名引擎。
/// 完整实现 Header 签名与 Query 预签名 URL，严格遵循阿里云 OSS V4 规范。
public enum OSSSignatureV4 {
    public static let algorithm = "OSS4-HMAC-SHA256"
    public static let product = "oss"
    public static let requestTerminator = "aliyun_v4_request"
    public static let unsignedPayload = "UNSIGNED-PAYLOAD"

    public struct SignedResult: Sendable, Equatable {
        public let authorizationHeader: String
        public let ossDate: String
        public let contentSHA256: String
        public let canonicalRequest: String
        public let stringToSign: String
        public let signature: String
    }

    /// 计算 OSS V4 Header 签名并返回需要附加到 HTTP 请求的头信息。
    public static func signHeaders(
        method: String,
        bucket: String,
        objectKey: String?,
        region: String,
        host: String,
        queryItems: [URLQueryItem] = [],
        headers: [String: String] = [:],
        payloadHash: String = unsignedPayload,
        credentials: OSSCredentials,
        date: Date = Date()
    ) -> SignedResult {
        let normalizedRegion = AliyunRegion.normalize(region)
        let isoDate = formatISO8601Basic(date)
        let shortDate = String(isoDate.prefix(8))

        // 合并请求头（统一小写 key）
        var lowerHeaders: [String: String] = [:]
        for (k, v) in headers {
            lowerHeaders[k.lowercased()] = v.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        lowerHeaders["host"] = host.trimmingCharacters(in: .whitespacesAndNewlines)
        lowerHeaders["x-oss-date"] = isoDate
        lowerHeaders["x-oss-content-sha256"] = payloadHash
        if let token = credentials.securityToken, !token.isEmpty {
            lowerHeaders["x-oss-security-token"] = token
        }

        // OSS V4 规范：
        // 默认必须参与签名的头：content-type, content-md5, 以及全部 x-oss-* 头；
        // 额外签名的头（如 host）写入 AdditionalHeaders。
        let additionalHeaders = ["host"]
        let signedHeaderNames = lowerHeaders.keys.filter { key in
            key == "content-type" ||
            key == "content-md5" ||
            key.hasPrefix("x-oss-") ||
            additionalHeaders.contains(key)
        }.sorted()

        let canonicalHeaders = signedHeaderNames
            .map { "\($0):\(lowerHeaders[$0] ?? "")\n" }
            .joined()

        let additionalHeadersString = additionalHeaders.sorted().joined(separator: ";")
        let canonicalURI = buildCanonicalURI(bucket: bucket, objectKey: objectKey)
        let canonicalQuery = buildCanonicalQueryString(queryItems)

        // CanonicalRequest = HTTPVerb + "\n" + CanonicalURI + "\n" + CanonicalQueryString + "\n"
        //                  + CanonicalHeaders + "\n" + AdditionalHeaders + "\n" + HashedPayload
        // 注意：canonicalHeaders 自身已带末尾换行，加上分隔换行后与 AdditionalHeaders 之间正好有一个空行。
        let canonicalRequest = [
            method.uppercased(),
            canonicalURI,
            canonicalQuery,
            canonicalHeaders,
            additionalHeadersString,
            payloadHash,
        ].joined(separator: "\n")

        let scope = "\(shortDate)/\(normalizedRegion)/\(product)/\(requestTerminator)"
        let hashedCanonicalRequest = sha256Hex(Data(canonicalRequest.utf8))

        let stringToSign = [
            algorithm,
            isoDate,
            scope,
            hashedCanonicalRequest,
        ].joined(separator: "\n")

        let signingKey = deriveSigningKey(
            secret: credentials.accessKeySecret,
            shortDate: shortDate,
            region: normalizedRegion
        )
        let signature = hmacSHA256Hex(key: signingKey, message: stringToSign)

        let credentialField = "\(credentials.accessKeyID)/\(scope)"
        let authHeader: String
        if additionalHeadersString.isEmpty {
            authHeader = "\(algorithm) Credential=\(credentialField),Signature=\(signature)"
        } else {
            authHeader = "\(algorithm) Credential=\(credentialField),AdditionalHeaders=\(additionalHeadersString),Signature=\(signature)"
        }

        return SignedResult(
            authorizationHeader: authHeader,
            ossDate: isoDate,
            contentSHA256: payloadHash,
            canonicalRequest: canonicalRequest,
            stringToSign: stringToSign,
            signature: signature
        )
    }

    /// 生成阿里云 OSS V4 Query 预签名 GET URL（用于私有 Bucket 缩略图预览与限时分享）。
    public static func presignedURL(
        method: String = "GET",
        profile: OSSProfile,
        objectKey: String,
        credentials: OSSCredentials,
        expiresIn: Int = 3600,
        extraQueryItems: [URLQueryItem] = [],
        date: Date = Date()
    ) -> URL? {
        let clampedExpires = min(max(expiresIn, 1), 604_800)
        let normalizedRegion = profile.normalizedRegion
        let isoDate = formatISO8601Basic(date)
        let shortDate = String(isoDate.prefix(8))
        let scope = "\(shortDate)/\(normalizedRegion)/\(product)/\(requestTerminator)"

        var queryItems = extraQueryItems
        queryItems.append(URLQueryItem(name: "x-oss-signature-version", value: algorithm))
        queryItems.append(URLQueryItem(name: "x-oss-credential", value: "\(credentials.accessKeyID)/\(scope)"))
        queryItems.append(URLQueryItem(name: "x-oss-date", value: isoDate))
        queryItems.append(URLQueryItem(name: "x-oss-expires", value: String(clampedExpires)))
        queryItems.append(URLQueryItem(name: "x-oss-additional-headers", value: "host"))
        if let token = credentials.securityToken, !token.isEmpty {
            queryItems.append(URLQueryItem(name: "x-oss-security-token", value: token))
        }

        let canonicalURI = buildCanonicalURI(bucket: profile.bucket, objectKey: objectKey)
        let canonicalQuery = buildCanonicalQueryString(queryItems)
        let canonicalHeaders = "host:\(profile.apiHost)\n"
        let canonicalRequest = [
            method.uppercased(),
            canonicalURI,
            canonicalQuery,
            canonicalHeaders,
            "host",
            unsignedPayload,
        ].joined(separator: "\n")

        let hashedCanonicalRequest = sha256Hex(Data(canonicalRequest.utf8))
        let stringToSign = [
            algorithm,
            isoDate,
            scope,
            hashedCanonicalRequest,
        ].joined(separator: "\n")

        let signingKey = deriveSigningKey(
            secret: credentials.accessKeySecret,
            shortDate: shortDate,
            region: normalizedRegion
        )
        let signature = hmacSHA256Hex(key: signingKey, message: stringToSign)

        let cleanKey = objectKey.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let encodedPath = OSSProfile.encodeObjectKeyForURLPath(cleanKey)
        let fullQuery = canonicalQuery + "&x-oss-signature=" + signature
        let urlString = "\(profile.scheme)://\(profile.apiHost)/\(encodedPath)?\(fullQuery)"
        return URL(string: urlString)
    }

    // MARK: - Helpers

    public static func buildCanonicalURI(bucket: String, objectKey: String?) -> String {
        let cleanBucket = bucket.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let cleanKey = (objectKey ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if cleanBucket.isEmpty {
            return "/"
        }
        if cleanKey.isEmpty {
            return "/\(rfc3986Encode(cleanBucket))/"
        }
        let encodedKey = OSSProfile.encodeObjectKeyForURLPath(cleanKey)
        return "/\(rfc3986Encode(cleanBucket))/\(encodedKey)"
    }

    public static func buildCanonicalQueryString(_ items: [URLQueryItem]) -> String {
        guard !items.isEmpty else { return "" }
        let encodedPairs: [(String, String?)] = items.map { item in
            (rfc3986Encode(item.name), item.value.map { rfc3986Encode($0) })
        }
        let sorted = encodedPairs.sorted { lhs, rhs in
            if lhs.0 != rhs.0 { return lhs.0 < rhs.0 }
            return (lhs.1 ?? "") < (rhs.1 ?? "")
        }
        return sorted.map { key, value in
            if let value, !value.isEmpty {
                return "\(key)=\(value)"
            }
            return key
        }.joined(separator: "&")
    }

    public static func rfc3986Encode(_ string: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")
        return string.addingPercentEncoding(withAllowedCharacters: allowed) ?? string
    }

    public static func formatISO8601Basic(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return formatter.string(from: date)
    }

    public static func deriveSigningKey(secret: String, shortDate: String, region: String) -> SymmetricKey {
        let kSecret = SymmetricKey(data: Data(("aliyun_v4" + secret).utf8))
        let kDate = SymmetricKey(data: Data(HMAC<SHA256>.authenticationCode(for: Data(shortDate.utf8), using: kSecret)))
        let kRegion = SymmetricKey(data: Data(HMAC<SHA256>.authenticationCode(for: Data(region.utf8), using: kDate)))
        let kService = SymmetricKey(data: Data(HMAC<SHA256>.authenticationCode(for: Data(product.utf8), using: kRegion)))
        let kSigning = SymmetricKey(data: Data(HMAC<SHA256>.authenticationCode(for: Data(requestTerminator.utf8), using: kService)))
        return kSigning
    }

    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func hmacSHA256Hex(key: SymmetricKey, message: String) -> String {
        HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: key)
            .map { String(format: "%02x", $0) }
            .joined()
    }

    public static func contentMD5Base64(_ data: Data) -> String {
        Data(Insecure.MD5.hash(data: data)).base64EncodedString()
    }
}
