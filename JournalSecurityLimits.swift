import Foundation
import ImageIO
#if os(iOS)
import PencilKit
#endif

enum JournalSecurityLimits {
    static let maximumAssetBytes = 48 * 1024 * 1024
    static let maximumNoteBytes = 32 * 1024 * 1024
    static let maximumImageBytes = 8 * 1024 * 1024
    static let maximumImages = 24
    static let maximumTextCharacters = 200_000
    static let maximumParagraphs = 2_000
    static let maximumPageHeight: CGFloat = 64_000
    static let maximumRasterPixels: CGFloat = 12_000_000

    static func validateImage(_ data: Data) throws {
        guard data.count <= maximumImageBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber,
              width.doubleValue > 0, height.doubleValue > 0,
              width.doubleValue * height.doubleValue <= 40_000_000 else {
            throw JournalStorageError.invalidData("Use a valid image smaller than 8 MB and 40 megapixels.")
        }
    }

    static func read(_ url: URL, maximum: Int) throws -> Data {
        guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= maximum else {
            throw JournalStorageError.invalidData("This file exceeds the journal's safe size limit.")
        }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let data = try file.read(upToCount: maximum + 1) ?? Data()
        guard data.count <= maximum else { throw JournalStorageError.invalidData("This file exceeds the journal's safe size limit.") }
        return data
    }

    static func validate(_ entry: Entry) throws {
        let pages = entry.pages
        guard pages.count <= JournalNotePage.maximumPages, Set(entry.pageIDs).count == pages.count,
              entry.title.utf8.count <= 16_000, entry.question.utf8.count <= 64_000,
              entry.title.count <= 4_000, entry.question.count <= 16_000,
              pages.reduce(0, { $0 + $1.bodyText.utf8.count }) <= maximumTextCharacters * 4,
              pages.reduce(0, { $0 + $1.bodyText.count }) <= maximumTextCharacters,
              entry.allImages.count <= maximumImages else {
            throw JournalStorageError.invalidData("This note exceeds the journal's safe content limits.")
        }
        let binaryBytes = entry.allImages.reduce(0, { $0 + $1.data.count }) + pages.reduce(0, { $0 + $1.ink.count }) + entry.photoInk.count + (entry.photo?.count ?? 0)
        guard binaryBytes <= maximumNoteBytes / 4 * 3 else {
            throw JournalStorageError.invalidData("This note contains too much image or drawing data. Use a separate note for additional content.")
        }
        for page in pages {
            guard page.bodyText.reduce(1, { $0 + ($1 == "\n" ? 1 : 0) }) <= maximumParagraphs,
                  page.bodyParagraphStyles.count <= maximumParagraphs,
                  page.desktopInk.count <= 25_000,
                  page.desktopInk.reduce(0, { $0 + $1.points.count }) <= 500_000 else {
                throw JournalStorageError.invalidData("This page exceeds the safe text or drawing limits.")
            }
            for stroke in page.desktopInk {
                if let clip = stroke.verticalClip {
                    guard clip.minY.isFinite, clip.maxY.isFinite, clip.minY <= clip.maxY,
                          abs(clip.minY) <= maximumPageHeight, abs(clip.maxY) <= maximumPageHeight else {
                        throw JournalStorageError.invalidData("A drawing exceeds the safe clipping limits.")
                    }
                }
                guard stroke.appearance.width.isFinite, stroke.appearance.width > 0, stroke.appearance.width <= 100,
                      stroke.points.allSatisfy({ $0.x.isFinite && $0.y.isFinite && abs($0.x) <= 100_000 && abs($0.y) <= maximumPageHeight }) else {
                    throw JournalStorageError.invalidData("A drawing exceeds the safe coordinate limits.")
                }
            }
            for image in page.images {
                try validateImage(image.data)
                guard image.x.isFinite, image.y.isFinite, image.width.isFinite, image.height.isFinite,
                      image.width > 0, image.height > 0, image.x >= 0, image.y >= 0,
                      image.x + image.width <= 600.01, image.y + image.height <= maximumPageHeight else {
                    throw JournalStorageError.invalidData("An image exceeds the journal's safe size or layout limits.")
                }
            }
            #if os(iOS)
            if !page.ink.isEmpty {
                guard let drawing = try? PKDrawing(data: page.ink), drawing.strokes.count <= 25_000,
                      drawing.strokes.reduce(0, { $0 + $1.path.count }) <= 500_000,
                      drawing.bounds.isEmpty || (drawing.bounds.minX.isFinite && drawing.bounds.maxX.isFinite &&
                        drawing.bounds.minY.isFinite && drawing.bounds.maxY.isFinite &&
                        abs(drawing.bounds.minX) <= 100_000 && abs(drawing.bounds.maxX) <= 100_000 &&
                        abs(drawing.bounds.minY) <= maximumPageHeight && abs(drawing.bounds.maxY) <= maximumPageHeight) else {
                    throw JournalStorageError.invalidData("The handwriting exceeds the journal's safe drawing limits.")
                }
            }
            #endif
            let pageHeight = JournalTypography.measuredPageHeight(for: page.bodyText, roles: page.bodyParagraphStyles, images: page.images)
            guard pageHeight.isFinite, pageHeight <= maximumPageHeight else {
                throw JournalStorageError.invalidData("This page is too long to display safely. Continue on a new page before saving.")
            }
        }
        guard try JSONEncoder().encode(entry).count <= maximumNoteBytes else {
            throw JournalStorageError.invalidData("This note is too large to save safely. Use a separate note for additional images.")
        }
    }
}
