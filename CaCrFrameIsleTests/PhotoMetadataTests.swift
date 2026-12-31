import Foundation
import Testing
import ImageIO

@testable import CaCrFrameIsle

struct PhotoMetadataTests {
    @Test func readsIptcGpsAndExifMetadata() {
        var details = MediaFile.Details(bytes: 1024)
        let info: [CFString: Any] = [
            kCGImagePropertyIPTCDictionary: [
                kCGImagePropertyIPTCKeywords: ["海岸", "日落"],
                kCGImagePropertyIPTCCaptionAbstract: "海边晚霞",
            ] as [CFString: Any],
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 31.2304,
                kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 121.4737,
                kCGImagePropertyGPSLongitudeRef: "E",
            ] as [CFString: Any],
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifISOSpeedRatings: [400],
                kCGImagePropertyExifFNumber: 4.0,
            ] as [CFString: Any],
        ]
        details.readImageProperties(info)
        #expect(details.keywords == ["海岸", "日落"])
        #expect(details.caption == "海边晚霞")
        #expect(details.location == "31.23040, 121.47370")
        #expect(details.iso == 400 && details.aperture == 4.0)
        #expect(details.hasRightsInfo && details.hasCaptureInfo)
    }

    @Test func westSouthAndInvalidGPSAreHandled() {
        var details = MediaFile.Details(bytes: 1)
        details.readImageProperties([
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 33.8688, kCGImagePropertyGPSLatitudeRef: "S",
                kCGImagePropertyGPSLongitude: 151.2093, kCGImagePropertyGPSLongitudeRef: "W",
            ] as [CFString: Any],
        ])
        #expect(details.location == "-33.86880, -151.20930")
        var invalid = MediaFile.Details(bytes: 1)
        invalid.readImageProperties([
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 123.0, kCGImagePropertyGPSLongitude: 10.0,
            ] as [CFString: Any],
        ])
        #expect(invalid.location == nil && !invalid.hasRightsInfo)
    }
}
