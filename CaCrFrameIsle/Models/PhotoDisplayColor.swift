import CoreGraphics
import CoreImage
import Foundation

/// 静态图片的显示色彩管理：广色域与 HDR 使用扩展线性空间渲染，保留超过 8 bit 与 1.0 的数值。
enum PhotoDisplayColor {
    static let linearSRGB =
        CGColorSpace(name: CGColorSpace.extendedLinearSRGB) ?? CGColorSpaceCreateDeviceRGB()
    static let linearP3 =
        CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3) ?? linearSRGB

    private static var wideGamutNames: Set<String> {
        [
            CGColorSpace.displayP3, CGColorSpace.extendedDisplayP3, CGColorSpace.linearDisplayP3,
            CGColorSpace.extendedLinearDisplayP3, CGColorSpace.displayP3_PQ, CGColorSpace.displayP3_HLG,
            CGColorSpace.extendedITUR_2020, CGColorSpace.extendedLinearITUR_2020,
        ].map { $0 as String }.reduce(into: Set<String>()) { $0.insert($1) }
    }

    private static var hdrNames: Set<String> {
        [
            CGColorSpace.displayP3_PQ, CGColorSpace.displayP3_HLG,
            CGColorSpace.extendedLinearDisplayP3, CGColorSpace.extendedDisplayP3,
        ].map { $0 as String }.reduce(into: Set<String>()) { $0.insert($1) }
    }

    static func isWideGamut(_ space: CGColorSpace?) -> Bool {
        guard let space, let name = space.name else { return false }
        return wideGamutNames.contains(name as String) || CGColorSpaceUsesExtendedRange(space)
    }

    static func isHDR(_ space: CGColorSpace?) -> Bool {
        guard let space, let name = space.name else { return false }
        return hdrNames.contains(name as String) || CGColorSpaceUsesExtendedRange(space)
    }

    static func usesEDR(_ image: CGImage) -> Bool {
        guard let space = image.colorSpace else { return false }
        return isHDR(space) || image.bitsPerComponent > 8
    }

    static func outputSpace(for source: CGColorSpace?) -> CGColorSpace {
        isWideGamut(source) ? linearP3 : linearSRGB
    }

    static func context(for space: CGColorSpace) -> CIContext {
        CIContext(options: [
            .cacheIntermediates: false,
            .workingColorSpace: space,
            .outputColorSpace: space,
        ])
    }

    static func render(
        _ image: CIImage, from rect: CGRect, colorSpace: CGColorSpace, extended: Bool
    ) -> CGImage? {
        guard !rect.isNull, rect.width >= 1, rect.height >= 1 else { return nil }
        let context = context(for: colorSpace)
        if extended {
            let wide = context.createCGImage(
                image, from: rect, format: .RGBAh, colorSpace: colorSpace)
            if let wide { return wide }
        }
        let deep = context.createCGImage(image, from: rect, format: .RGBA16, colorSpace: colorSpace)
        if let deep { return deep }
        let software = CIContext(options: [
            .cacheIntermediates: false, .workingColorSpace: colorSpace,
            .outputColorSpace: colorSpace, .useSoftwareRenderer: true,
        ])
        return software.createCGImage(
            image, from: rect, format: extended ? .RGBAh : .RGBA16, colorSpace: colorSpace)
            ?? software.createCGImage(image, from: rect, format: .RGBA8, colorSpace: colorSpace)
    }
}
