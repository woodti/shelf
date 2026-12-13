import Foundation
import Testing
@testable import ShelfCore

@Suite("OSSSignatureV4 Tests")
struct OSSSignatureV4Tests {
    @Test("Region normalization strips protocol, domain, and oss- prefix")
    func regionNormalization() {
        #expect(AliyunRegion.normalize("cn-hangzhou") == "cn-hangzhou")
        #expect(AliyunRegion.normalize("oss-cn-shanghai") == "cn-shanghai")
        #expect(AliyunRegion.normalize("https://oss-cn-beijing.aliyuncs.com") == "cn-beijing")
        #expect(AliyunRegion.normalize("  OSS-AP-SOUTHEAST-1 ") == "ap-southeast-1")
    }

    @Test("Canonical URI includes bucket prefix and encodes special chars")
    func canonicalURI() {
        #expect(OSSSignatureV4.buildCanonicalURI(bucket: "my-bucket", objectKey: nil) == "/my-bucket/")
        #expect(OSSSignatureV4.buildCanonicalURI(bucket: "my-bucket", objectKey: "") == "/my-bucket/")
        #expect(
            OSSSignatureV4.buildCanonicalURI(bucket: "my-bucket", objectKey: "blog/2026/hello world.png")
                == "/my-bucket/blog/2026/hello%20world.png"
        )
    }

    @Test("Canonical query sorts lexicographically and handles empty values")
    func canonicalQuery() {
        let query = OSSSignatureV4.buildCanonicalQueryString([
            URLQueryItem(name: "prefix", value: "blog/2026/"),
            URLQueryItem(name: "list-type", value: "2"),
            URLQueryItem(name: "delete", value: ""),
        ])
        #expect(query == "delete&list-type=2&prefix=blog%2F2026%2F")
    }

    @Test("V4 Header signing produces deterministic OSS4-HMAC-SHA256 authorization")
    func deterministicV4Signature() {
        let creds = OSSCredentials(
            accessKeyID: "LTAI5tDemoKeyID",
            accessKeySecret: "DemoSecretKey1234567890"
        )
        let fixedDate = Date(timeIntervalSince1970: 1_765_620_000)

        let result1 = OSSSignatureV4.signHeaders(
            method: "PUT",
            bucket: "demo-bucket",
            objectKey: "blog/2026/cover.avif",
            region: "oss-cn-hangzhou",
            host: "demo-bucket.oss-cn-hangzhou.aliyuncs.com",
            headers: ["Content-Type": "image/avif"],
            credentials: creds,
            date: fixedDate
        )
        let result2 = OSSSignatureV4.signHeaders(
            method: "PUT",
            bucket: "demo-bucket",
            objectKey: "blog/2026/cover.avif",
            region: "cn-hangzhou",
            host: "demo-bucket.oss-cn-hangzhou.aliyuncs.com",
            headers: ["content-type": "image/avif"],
            credentials: creds,
            date: fixedDate
        )

        #expect(result1 == result2)
        #expect(result1.authorizationHeader.hasPrefix("OSS4-HMAC-SHA256 Credential=LTAI5tDemoKeyID/20251213/cn-hangzhou/oss/aliyun_v4_request,AdditionalHeaders=host,Signature="))
        #expect(result1.signature.count == 64)
        #expect(result1.canonicalRequest.contains("/demo-bucket/blog/2026/cover.avif"))
        #expect(result1.canonicalRequest.contains("content-type:image/avif"))
        #expect(result1.canonicalRequest.contains("x-oss-content-sha256:UNSIGNED-PAYLOAD"))
    }

    @Test("Presigned V4 URL embeds credential scope, expiry, x-oss-process, and signature")
    func presignedURLGeneration() throws {
        let profile = OSSProfile(
            name: "Private",
            region: "cn-shanghai",
            bucket: "private-assets",
            accessKeyID: "LTAI5tDemoKeyID",
            isPrivateBucket: true
        )
        let creds = OSSCredentials(
            accessKeyID: "LTAI5tDemoKeyID",
            accessKeySecret: "DemoSecretKey1234567890",
            securityToken: "STS-TOKEN-XYZ"
        )
        let fixedDate = Date(timeIntervalSince1970: 1_765_620_000)
        let url = try #require(OSSSignatureV4.presignedURL(
            profile: profile,
            objectKey: "docs/diagram 1.png",
            credentials: creds,
            expiresIn: 600,
            extraQueryItems: [URLQueryItem(name: "x-oss-process", value: "image/resize,w_800")],
            date: fixedDate
        ))

        let abs = url.absoluteString
        #expect(abs.hasPrefix("https://private-assets.oss-cn-shanghai.aliyuncs.com/docs/diagram%201.png?"))
        #expect(abs.contains("x-oss-signature-version=OSS4-HMAC-SHA256"))
        #expect(abs.contains("x-oss-expires=600"))
        #expect(abs.contains("x-oss-security-token=STS-TOKEN-XYZ"))
        #expect(abs.contains("x-oss-process=image%2Fresize%2Cw_800"))
        #expect(abs.contains("x-oss-signature="))
    }
}
