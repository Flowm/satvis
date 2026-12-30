import Testing

@testable import SatvisRender

struct TVResolutionTests {
    /// The TV app's stage: 1,080 points scaled down by 1.75.
    private static let stage = 1080 / 1.75

    @Test func offersNoMoreThanTheScreenHas() {
        #expect(TVResolution.offered(lines: 2160) == [.hd, .quadHD, .ultraHD])
        #expect(TVResolution.offered(lines: 1080) == [.hd])
        // A 720p television still gets a drawable to scale down.
        #expect(TVResolution.offered(lines: 720) == [.hd])
        #expect(TVResolution.automatic(lines: 2160, device: nil) == .hd)
    }

    @Test(arguments: TVResolution.allCases) func aLinksRatioDrawsWholePixels(_ resolution: TVResolution) {
        let ratio = "\(resolution.ratio(stage: Self.stage))"
        let pixels = TVResolution.pixelsPerPoint(ratio, stage: Self.stage, lines: 2160, automatic: .hd)
        #expect(abs(pixels * Self.stage - Double(resolution.rawValue)) < 1e-9)
    }

    @Test func nativeIsWhatTheDeviceDrawsInTime() {
        #expect(abs(TVResolution.pixelsPerPoint("native", stage: Self.stage, lines: 2160, automatic: .quadHD) * Self.stage - 1440) < 1e-9)
    }

    @Test func aRatioFromAnotherScreenStaysUnderThisOnes() {
        #expect(TVResolution.pixelsPerPoint("2", stage: Self.stage, lines: 2160, automatic: .hd) == 2)
        #expect(abs(TVResolution.pixelsPerPoint("4", stage: Self.stage, lines: 2160, automatic: .hd) * Self.stage - 2160) < 1e-9)
        #expect(abs(TVResolution.pixelsPerPoint("3.5", stage: Self.stage, lines: 1080, automatic: .hd) * Self.stage - 1080) < 1e-9)
    }
}
