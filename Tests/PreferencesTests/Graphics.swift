import Metal
import XCTest

/// Machines that only build, such as GitHub's, may have no graphics chip to draw a scene with.
func graphics() throws -> MTLDevice {
  guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("no graphics chip here") }
  return device
}
