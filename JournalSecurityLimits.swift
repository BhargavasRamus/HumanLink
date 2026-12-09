import Foundation
import ImageIO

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
        let binaryBytes = entry.images.reduce(0, { $0 + $1.data.count }) + entry.ink.count + entry.photoInk.count + (entry.photo?.count ?? 0)
        guard binaryBytes <= maximumNoteBytes / 4 * 3 else {
            throw JournalStorageError.invalidData("This note contains too much image or drawing data. Use a separate note for additional content.")
        }
        guard entry.title.utf8.count <= 16_000, entry.question.utf8.count <= 64_000,
              entry.bodyText.utf8.count <= maximumTextCharacters * 4,
              entry.title.count <= 4_000, entry.question.count <= 16_000,
              entry.bodyText.count <= maximumTextCharacters,
              entry.bodyText.reduce(1, { $0 + ($1 == "\n" ? 1 : 0) }) <= maximumParagraphs,
              entry.images.count <= maximumImages, entry.bodyParagraphStyles.count <= maximumParagraphs,
              entry.desktopInk.count <= 25_000, entry.desktopPhotoInk.count <= 25_000,
              entry.desktopInk.reduce(0, { $0 + $1.points.count }) <= 500_000,
              entry.desktopPhotoInk.reduce(0, { $0 + $1.points.count }) <= 500_000 else {
            throw JournalStorageError.invalidData("This note exceeds the journal's safe content limits.")
        }
        for image in entry.images {
            try validateImage(image.data)
            guard image.data.count <= maximumImageBytes, image.x.isFinite, image.y.isFinite,
                  image.width.isFinite, image.height.isFinite, image.width > 0, image.height > 0,
                  image.x >= 0, image.y >= 0, image.x + image.width <= 600.01,
                  image.y + image.height <= maximumPageHeight else {
                throw JournalStorageError.invalidData("An image exceeds the journal's safe size or layout limits.")
            }
        }
        let pageHeight = JournalTypography.measuredPageHeight(for: entry.bodyText, roles: entry.bodyParagraphStyles, images: entry.images)
        guard pageHeight.isFinite, pageHeight <= maximumPageHeight else {
            throw JournalStorageError.invalidData("This note is too long to display safely. Split its text into separate notes before saving.")
        }
        guard try JSONEncoder().encode(entry).count <= maximumNoteBytes else {
            throw JournalStorageError.invalidData("This note is too large to save safely. Use a separate note for additional images.")
        }
    }
}
