import CoreML
import CoreVideo
import XCTest
@testable import ParticleVJ

final class DepthTests: XCTestCase {
    func testPercentileRangeIgnoresOutliers() throws {
        var values = (0..<1000).map { Float($0) / 999 }
        values += [-50, 80]   // a couple of extreme pixels
        let range = try XCTUnwrap(DepthEstimator.percentileRange(values))
        XCTAssertEqual(range.low, 0.01, accuracy: 0.01)
        XCTAssertEqual(range.high, 0.99, accuracy: 0.01)
    }

    func testPercentileRangeOfFlatImageIsNotEmpty() throws {
        let range = try XCTUnwrap(DepthEstimator.percentileRange(Array(repeating: 2, count: 100)))
        XCTAssertGreaterThan(range.high, range.low, "a flat map must not divide by zero")
        XCTAssertNil(DepthEstimator.percentileRange([]))
    }

    func testRangeJumpsOnNewSourceAndEasesWithinOne() {
        var r = DepthRange()
        r.update((low: 2, high: 10), sourceID: 1)
        XCTAssertEqual(r.low, 2)
        XCTAssertEqual(r.high, 10)
        r.update((low: 6, high: 14), sourceID: 1)
        XCTAssertEqual(r.low, 3, accuracy: 1e-5)
        XCTAssertEqual(r.high, 11, accuracy: 1e-5)
        r.update((low: 100, high: 200), sourceID: 2)
        XCTAssertEqual(r.low, 100)
        XCTAssertEqual(r.high, 200)
    }

    func testMeasureRangeReadsHalfFloatBuffer() throws {
        var pb: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 64, 32, kCVPixelFormatType_OneComponent16Half, nil, &pb), kCVReturnSuccess)
        let buffer = try XCTUnwrap(pb)
        CVPixelBufferLockBaseAddress(buffer, [])
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer))
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<32 {
            let row = (base + y * rowBytes).assumingMemoryBound(to: UInt16.self)
            // 0 (left, far) … 63 (right, near), as halves: whole numbers < 2048 are exact.
            for x in 0..<64 { row[x] = Self.half(Float(x)) }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        let range = try XCTUnwrap(DepthEstimator.measureRange(buffer))
        XCTAssertEqual(range.low, 0, accuracy: 1)
        XCTAssertEqual(range.high, 60, accuracy: 1)   // every 4th column: 0, 4, … 60
    }

    /// Float → half for small whole numbers (test data only).
    private static func half(_ v: Float) -> UInt16 {
        guard v != 0 else { return 0 }
        let bits = v.bitPattern
        let exponent = Int((bits >> 23) & 0xFF) - 127 + 15
        return UInt16(exponent) << 10 | UInt16((bits >> 13) & 0x3FF)
    }

    func testHalfToFloat() {
        XCTAssertEqual(DepthEstimator.halfToFloat(0x3C00), 1)
        XCTAssertEqual(DepthEstimator.halfToFloat(0xC000), -2)
        XCTAssertEqual(DepthEstimator.halfToFloat(0x3555), 0.333251953125)
        XCTAssertEqual(DepthEstimator.halfToFloat(0x0001), 0x1p-24)   // smallest subnormal
        XCTAssertEqual(DepthEstimator.halfToFloat(0x8000), 0)
        XCTAssertTrue(DepthEstimator.halfToFloat(0x7C00).isInfinite)
        XCTAssertTrue(DepthEstimator.halfToFloat(0x7E00).isNaN)
        XCTAssertEqual(DepthEstimator.halfToFloat(Self.half(60)), 60)
    }

    func testDepthSourceParameterDefaultsToBrightness() {
        let p = ParameterRegistry.definition(.depthSource)
        XCTAssertEqual(p.defaultValue, Float(DepthSourceBrightness.rawValue))
        XCTAssertEqual(p.sanitize(0.8), Float(DepthSourceAI.rawValue))
    }

    /// The bundled model (when Tools/fetch-depth-model.sh has been run) loads and produces
    /// a half-float map at its input size.
    func testBundledModelRuns() throws {
        guard let url = Bundle.main.url(forResource: DepthEstimator.modelName, withExtension: "mlmodelc") else {
            throw XCTSkip("Depth model not bundled; run Tools/fetch-depth-model.sh")
        }
        let config = MLModelConfiguration()
        config.computeUnits = .cpuAndNeuralEngine
        let model = try MLModel(contentsOf: url, configuration: config)
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, DepthEstimator.inputWidth, DepthEstimator.inputHeight, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pb)
        let input = try MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: try XCTUnwrap(pb))])
        let depth = try XCTUnwrap(model.prediction(from: input).featureValue(for: "depth")?.imageBufferValue)
        XCTAssertEqual(CVPixelBufferGetWidth(depth), DepthEstimator.inputWidth)
        XCTAssertEqual(CVPixelBufferGetHeight(depth), DepthEstimator.inputHeight)
        XCTAssertEqual(CVPixelBufferGetPixelFormatType(depth), kCVPixelFormatType_OneComponent16Half)
    }
}
