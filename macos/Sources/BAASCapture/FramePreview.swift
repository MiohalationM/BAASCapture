import ImageIO
import SwiftUI

/// Keep only the images on screen. Decode PNGs away from the main actor and
/// discard late results if the user has already selected a different frame.
actor FrameDecoder {
    static let shared = FrameDecoder()

    func decode(_ path: String) -> CGImage? {
        guard !Task.isCancelled,
              let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil)
        else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }
}

struct FramePreview: View {
    let path: String
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                Color.clear
            }
        }
        .task(id: path) {
            image = nil
            let decoded = await FrameDecoder.shared.decode(path)
            if !Task.isCancelled { image = decoded }
        }
    }
}
