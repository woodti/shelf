import Foundation
import Testing
@testable import ShelfCore

@Suite("PathTemplate & LinkFormatter Tests")
struct PathTemplateAndLinkTests {
    @Test("PathTemplate interpolates date, slug, hash, dimensions, and basePath")
    func pathTemplateRender() {
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 12
        comps.day = 13
        comps.hour = 9
        comps.minute = 5
        comps.second = 3
        comps.timeZone = TimeZone(secondsFromGMT: 0)
        let date = Calendar(identifier: .gregorian).date(from: comps)!

        let ctx = PathTemplate.Context(
            originalBaseName: "我的 网站 封面图!",
            fileExtension: "avif",
            contentHash: "abcdef1234567890",
            date: date,
            width: 1920,
            height: 1080
        )
        let key = PathTemplate.render(
            basePath: "/site/assets/",
            template: "{year}/{month}/{slug}-{width}x{height}-{shortHash}.{ext}",
            context: ctx,
            timeZone: TimeZone(secondsFromGMT: 0)!
        )
        #expect(key.hasPrefix("site/assets/2026/12/"))
        #expect(key.hasSuffix("-1920x1080-abcdef12.avif"))
        #expect(!key.contains(" "))
    }

    @Test("OSSImageProcess builds valid x-oss-process strings and skips SVG/GIF")
    func ossProcessBuilder() {
        let rules = OSSProcessRules(
            autoOrient: true,
            resizeWidth: 1200,
            resizeMode: .lfit,
            limitNoUpscale: true,
            quality: 82,
            format: .webp
        )
        let proc = OSSImageProcess.rules(rules)
        #expect(proc.queryValue == "image/auto-orient,1/resize,m_lfit,w_1200,limit_1/quality,q_82/format,webp")

        let applied = proc.applying(to: "https://cdn.example.com/blog/demo.png")
        #expect(applied == "https://cdn.example.com/blog/demo.png?x-oss-process=image/auto-orient,1/resize,m_lfit,w_1200,limit_1/quality,q_82/format,webp")

        #expect(proc.applying(to: "https://cdn.example.com/logo.svg") == "https://cdn.example.com/logo.svg")
        #expect(proc.applying(to: "https://cdn.example.com/anim.gif") == "https://cdn.example.com/anim.gif")

        let named = OSSImageProcess.namedStyle("blog-webp")
        #expect(named.queryValue == "style/blog-webp")
    }

    @Test("LinkFormatter outputs Markdown, CLS-safe HTML img, responsive picture, and JSX")
    func linkFormatterOutputs() {
        let url = "https://cdn.example.com/site/hero.png"
        let md = LinkFormatter.format(url: url, alt: "Hero Banner", filename: "hero.png", width: 1400, height: 700, format: .markdown)
        #expect(md == "![Hero Banner](https://cdn.example.com/site/hero.png)")

        let img = LinkFormatter.format(url: url, alt: "Hero \"1\"", filename: "hero.png", width: 1400, height: 700, format: .htmlImage)
        #expect(img.contains("width=\"1400\" height=\"700\""))
        #expect(img.contains("loading=\"lazy\" decoding=\"async\""))
        #expect(img.contains("alt=\"Hero &quot;1&quot;\""))

        let pic = LinkFormatter.format(url: url, alt: "Hero", filename: "hero.png", width: 1000, height: 500, format: .htmlPicture)
        #expect(pic.contains("<picture>"))
        #expect(pic.contains("type=\"image/avif\""))
        #expect(pic.contains("type=\"image/webp\""))
        #expect(pic.contains("480w"))
        #expect(pic.contains("800w"))
        #expect(!pic.contains("1600w"))

        let jsx = LinkFormatter.format(url: url, alt: "Hero", filename: "hero.png", width: 1400, height: 700, format: .jsxImage)
        #expect(jsx == "<Image src=\"https://cdn.example.com/site/hero.png\" alt=\"Hero\" width={1400} height={700} loading=\"lazy\" />")
    }
}
