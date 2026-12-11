import AppKit
import PDFKit
import Security
import PencilKit

// Compile with -D EXPORT_CHECK and the app's Swift source files.
@main struct JournalExportChecks {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let root = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? FileManager.default.currentDirectoryPath)
        let output = root.appendingPathComponent("output/pdf", isDirectory: true)
        let temporary = root.appendingPathComponent("tmp/pdfs", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)

        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 360, pixelsHigh: 220,
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                     isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor(calibratedRed: 0.22, green: 0.45, blue: 0.55, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: 360, height: 220).fill()
        NSColor(calibratedRed: 0.7, green: 0.8, blue: 0.65, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: 210, y: 40, width: 100, height: 100)).fill()
        ("FIELD OBSERVATION" as NSString).draw(at: NSPoint(x: 24, y: 168), withAttributes: [
            .font: TrailTypography.native(20, face: .medium), .foregroundColor: NSColor.white
        ])
        NSGraphicsContext.restoreGraphicsState()
        let imageData = bitmap.representation(using: .png, properties: [:])!
        try imageData.write(to: temporary.appendingPathComponent("sample-image.png"))

        var image = JournalImage(data: imageData)
        let aspect = image.height / image.width
        image.move(to: CGPoint(x: -100, y: 900))
        precondition(image.x >= 12 && image.y + image.height <= 728, "Moving must stay inside the page")
        image.resize(to: 5000)
        precondition(image.x + image.width <= 588.01 && image.y + image.height <= 728.01)
        precondition(abs(image.height / image.width - aspect) < 0.001, "Resize must preserve aspect ratio")

        var note = Entry()
        note.title = "Riverbank observations"
        note.question = "How does the waterline change after rain?"
        note.bodyText = "Riverbank journal\nA field observation follows the ruled lines.\nThe water tells a story."
        note.bodyParagraphStyles = [.title, .body, .quote]
        var first = JournalImage(data: imageData)
        first.move(to: CGPoint(x: 80, y: 170))
        var second = JournalImage(data: imageData, maximumWidth: 150, maximumHeight: 150)
        second.move(to: CGPoint(x: 380, y: 390))
        note.images = [first, second]
        note.desktopInk = [InkStroke(points: [InkPoint(x: 60, y: 60), InkPoint(x: 350, y: 60),
                                             InkPoint(x: 350, y: 260), InkPoint(x: 60, y: 260),
                                             InkPoint(x: 60, y: 60)])]
        note.desktopInk.append(InkStroke(points: [InkPoint(x: 70, y: 300), InkPoint(x: 330, y: 300)],
                                        appearance: InkAppearance(style: .pencil, color: .blue, width: 2)))
        note.desktopInk.append(InkStroke(points: [InkPoint(x: 70, y: 340), InkPoint(x: 330, y: 340)],
                                        appearance: InkAppearance(style: .highlighter, color: .yellow, width: 18)))
        let before = try JSONEncoder().encode(note)
        let restored = try JSONDecoder().decode(Entry.self, from: before)
        precondition(restored.images.count == 2 && restored.images[1].data == imageData)
        precondition(restored.images[0].x == first.x && restored.images[1].width == second.width)
        precondition(restored.desktopInk[1].appearance.style == .pencil && restored.desktopInk[1].appearance.color == .blue)
        precondition(restored.desktopInk[2].appearance.width == 18 && restored.bodyText == note.bodyText)
        precondition(restored.bodyParagraphStyles == [.title, .body, .quote])

        var legacy = try JSONSerialization.jsonObject(with: before) as! [String: Any]
        legacy.removeValue(forKey: "images")
        legacy["photo"] = imageData.base64EncodedString()
        legacy["desktopPhotoInk"] = [["id": UUID().uuidString, "points": [["x": 10, "y": 20]]]]
        let migrated = try JSONDecoder().decode(Entry.self, from: JSONSerialization.data(withJSONObject: legacy))
        precondition(migrated.images.count == 1 && migrated.images[0].data == imageData && migrated.photo == nil)
        precondition(migrated.desktopInk.count == 4 && migrated.desktopPhotoInk.isEmpty)
        let migratedAgain = try JSONDecoder().decode(Entry.self, from: JSONEncoder().encode(migrated))
        precondition(migratedAgain.images.count == 1 && migratedAgain.desktopInk.count == 4, "Migration must not duplicate content")
        let legacyArchive = try JournalArchive.load(JSONEncoder().encode([note]))
        precondition(legacyArchive.entries.count == 1 && legacyArchive.groups.isEmpty)
        let group = JournalGroup(name: "River traditions")
        note.groupID = group.id
        let archive = try JournalArchive.load(JSONEncoder().encode(JournalArchive(entries: [note], groups: [group])))
        precondition(archive.entries[0].groupID == archive.groups[0].id)
        note.groupID = nil

        for theme in TrailTheme.allCases {
            let data = try GoodnotesExport.pdf(entry: nil, theme: theme)
            let pdf = PDFDocument(data: data)!
            precondition(pdf.pageCount == 1 && pdf.page(at: 0)!.bounds(for: .mediaBox).size == CGSize(width: 600, height: 740))
            let name = theme == .fieldJournal ? "HumanTrail-Field-Journal.pdf" : "HumanTrail-Expedition-Desk.pdf"
            try data.write(to: output.appendingPathComponent(name))
        }
        let sample = try GoodnotesExport.pdf(entry: note, theme: .fieldJournal)
        let samplePDF = PDFDocument(data: sample)!
        precondition(samplePDF.pageCount == 1 && samplePDF.string?.contains("Riverbank journal") == true)
        precondition(samplePDF.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String == note.title)
        precondition(samplePDF.documentAttributes?[PDFDocumentAttribute.subjectAttribute] as? String == note.question)
        try sample.write(to: temporary.appendingPathComponent("inline-images-sample.pdf"))
        let after = try JSONEncoder().encode(note)
        let beforeObject = try JSONSerialization.jsonObject(with: before) as! NSDictionary
        let afterObject = try JSONSerialization.jsonObject(with: after) as! NSDictionary
        precondition(beforeObject == afterObject, "Export must not mutate the original note")
        try checkEraserExport(note: note, temporary: temporary)
        try checkBoundaryInkExport(temporary: temporary)

        note.title = "Notes / on: water?"
        precondition(!GoodnotesExport.filename(entry: note, theme: .fieldJournal).contains("/"))
        note.question = Array(repeating: "A long question should wrap completely without losing any words.", count: 30).joined(separator: " ") + " FINAL QUESTION MARKER"
        let longPDF = PDFDocument(data: try GoodnotesExport.pdf(entry: note, theme: .expeditionDesk))!
        try longPDF.dataRepresentation()!.write(to: temporary.appendingPathComponent("long-text-sample.pdf"))
        let longText = longPDF.documentAttributes?[PDFDocumentAttribute.subjectAttribute] as? String
        precondition(longText?.contains("FINAL QUESTION MARKER") == true, "Long note details must survive in PDF metadata without expanding the paper")
        var overflow = Entry()
        overflow.bodyText = "FIRST BODY MARKER " + String(repeating: "Wrapped typed text. ", count: 500) + " FINAL BODY MARKER"
        let overflowPDF = PDFDocument(data: try GoodnotesExport.pdf(entry: overflow, theme: .fieldJournal))!
        precondition(overflowPDF.pageCount > 1)
        for index in 0..<overflowPDF.pageCount {
            precondition(overflowPDF.page(at: index)!.bounds(for: .mediaBox).size == CGSize(width: 600, height: 740))
        }
        let bodyWords = overflowPDF.string!.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        precondition(bodyWords.contains("FIRST BODY MARKER") && bodyWords.contains("FINAL BODY MARKER"))
        try overflowPDF.dataRepresentation()!.write(to: temporary.appendingPathComponent("automatic-pages.pdf"))
        let ruled = RuledTextLayout(text: "A title\nA subtitle\nA body paragraph long enough to wrap naturally onto the following ruled line without shrinking its font size.\nA quotation.",
                                   roles: [.title, .subtitle, .body, .quote])
        let range = ruled.manager.glyphRange(for: ruled.container)
        var lineNumber: CGFloat = 0
        ruled.manager.enumerateLineFragments(forGlyphRange: range) { rect, _, _, glyphs, _ in
            let baseline = rect.minY + ruled.manager.location(forGlyphAt: glyphs.location).y + JournalTypography.topInset
            precondition(abs(baseline - (42 + 32 * lineNumber)) < 0.1, "Every paragraph style must sit on the ruled baseline")
            lineNumber += 1
        }
        precondition(lineNumber >= 5, "Body text should wrap without changing its font")
        for face in TrailFontFace.allCases {
            let font = TrailTypography.native(18, face: face)
            precondition(font.fontName == face.rawValue, "Every Helvetica Neue face must be available")
        }
        for face in TrailJournalFontFace.allCases {
            let font = TrailTypography.nativeJournal(18, face: face)
            precondition(font.fontName == face.rawValue && font.familyName == TrailTypography.journalFontFamily,
                         "Every bundled Courier Prime face must resolve without a fallback")
            let narrow = ("iiii 1111" as NSString).size(withAttributes: [.font: font]).width
            let wide = ("WWWW 0000" as NSString).size(withAttributes: [.font: font]).width
            precondition(abs(narrow - wide) < 0.01, "The typewriter faces must preserve monospaced character widths")
        }
        let expectedFaces: [JournalParagraphRole: TrailJournalFontFace] = [
            .title: .bold, .subtitle: .regular, .body: .regular, .quote: .italic
        ]
        for role in JournalParagraphRole.allCases {
            let font = JournalTypography.attributes(for: role)[.font] as! NSFont
            precondition(font.fontName == expectedFaces[role]!.rawValue && font.pointSize == role.size,
                         "Journal presets must use the correct typewriter face at their fixed sizes")
        }
        try writeTypewriterSamples(temporary: temporary)
        try checkImageTextFlow(imageData: imageData, temporary: temporary)
        let chosen = try ChatGPTConnection.parseSuggestion("{\"group_id\":\"\(group.id.uuidString)\",\"name\":\"ignored\",\"reason\":\"Related topic\"}", groups: [group])
        precondition(chosen.groupID == group.id && chosen.name == group.name)
        do {
            _ = try ChatGPTConnection.parseSuggestion("{\"group_id\":\"\(UUID())\",\"name\":\"Unknown\",\"reason\":\"Test\"}", groups: [group])
            preconditionFailure("Unknown AI group IDs must be rejected")
        } catch {}
        try checkIdentitySignatures()
        #if os(macOS)
        let server = try ChatGPTCallbackServer(state: "test-state")
        let port = try await server.start()
        async let callback = server.waitForCallback()
        let (_, badResponse) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/auth/callback?state=wrong&code=fixture")!)
        precondition((badResponse as? HTTPURLResponse)?.statusCode == 400)
        let (_, goodResponse) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/auth/callback?state=test-state&code=fixture")!)
        precondition((goodResponse as? HTTPURLResponse)?.statusCode == 200)
        let callbackURL = try await callback
        precondition(callbackURL.query?.contains("test-state") == true)
        server.cancel()
        #endif
        print("Passed: image layout, styled strokes, stroke eraser PDF output, typed text, group storage, migrations, PDF content, AI group validation, signed identity checks and OAuth callback state.")
    }

    @MainActor static func writeTypewriterSamples(temporary: URL) throws {
        var note = Entry()
        note.title = "The typewriter journal"
        note.question = "What is worth noticing today?"
        note.bodyText = "Morning pages\nA slower kind of writing\nAt 07:30, the room was quiet. One thought became a sentence; the next found its own line.\nPaper, ink, and a little room to think."
        note.bodyParagraphStyles = [.title, .subtitle, .body, .quote]
        for theme in TrailTheme.allCases {
            let data = try GoodnotesExport.pdf(entry: note, theme: theme)
            let name = theme == .fieldJournal ? "typewriter-field-journal.pdf" : "typewriter-expedition-desk.pdf"
            try data.write(to: temporary.appendingPathComponent(name))
        }
    }

    @MainActor static func checkEraserExport(note: Entry, temporary: URL) throws {
        var erased = note
        erased.desktopInk = JournalStrokeEraser.removing(from: note.desktopInk, start: InkPoint(x: 200, y: 290),
                                                       end: InkPoint(x: 200, y: 310), width: 20)
        precondition(erased.desktopInk.count == 4)
        precondition(erased.desktopInk.first?.id == note.desktopInk[0].id && erased.desktopInk.last?.id == note.desktopInk[2].id)
        let data = try GoodnotesExport.pdf(entry: erased, theme: .fieldJournal)
        try data.write(to: temporary.appendingPathComponent("stroke-eraser-sample.pdf"))
        let actual = PDFDocument(data: data)!
        precondition(actual.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String == note.title)
        precondition(actual.documentAttributes?[PDFDocumentAttribute.subjectAttribute] as? String == note.question)
        var expected = note
        expected.desktopInk = [note.desktopInk[0],
            InkStroke(points: [InkPoint(x: 70, y: 300), InkPoint(x: 189, y: 300)], appearance: note.desktopInk[1].appearance),
            InkStroke(points: [InkPoint(x: 211, y: 300), InkPoint(x: 330, y: 300)], appearance: note.desktopInk[1].appearance),
            note.desktopInk[2]]
        func pixels(_ pdf: PDFDocument) -> Data {
            let image = pdf.page(at: 0)!.thumbnail(of: CGSize(width: 600, height: 1000), for: .mediaBox)
            let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil)!
            return cg.dataProvider!.data! as Data
        }
        let expectedPDF = PDFDocument(data: try GoodnotesExport.pdf(entry: expected, theme: .fieldJournal))!
        let originalPDF = PDFDocument(data: try GoodnotesExport.pdf(entry: note, theme: .fieldJournal))!
        precondition(pixels(actual) == pixels(expectedPDF), "PDF must retain both ends of partially erased strokes, text, photos and ruling")
        precondition(pixels(actual) != pixels(originalPDF), "Erased handwriting must visibly disappear in the PDF")
    }

    @MainActor static func checkBoundaryInkExport(temporary: URL) throws {
        func pixels(_ pdf: PDFDocument, _ index: Int) -> Data {
            let image = pdf.page(at: index)!.thumbnail(of: CGSize(width: 600, height: 740), for: .mediaBox)
            return image.cgImage(forProposedRect: nil, context: nil, hints: nil)!.dataProvider!.data! as Data
        }
        let blank = PDFDocument(data: try GoodnotesExport.pdf(entry: nil, theme: .fieldJournal))!
        var source = Entry()
        source.desktopInk = [InkStroke(points: [InkPoint(x: 100, y: 680), InkPoint(x: 100, y: 720)],
                                       appearance: InkAppearance(style: .pen, color: .blue, width: 20))]
        let before = PDFDocument(data: try GoodnotesExport.pdf(entry: source, theme: .fieldJournal))!
        let band = JournalPagination.slices(for: source.pages)[0].sourceRect
        source.desktopInk = JournalInkPageClear.desktop(source.desktopInk, in: band)
        let cleared = PDFDocument(data: try GoodnotesExport.pdf(entry: source, theme: .fieldJournal))!
        precondition(pixels(cleared, 0) == pixels(blank, 0), "Round caps must not leak back onto a cleared sheet")
        precondition(pixels(cleared, 1) == pixels(before, 1), "Clearing must preserve the adjacent sheet's exact rendered ink")
        let decoded = try JSONDecoder().decode(Entry.self, from: JSONEncoder().encode(source))
        precondition(decoded.desktopInk[0].verticalClip?.minY == 688)
        try cleared.dataRepresentation()!.write(to: temporary.appendingPathComponent("boundary-clear.pdf"))

        let points = [680.0, 720.0].enumerated().map { index, y in
            PKStrokePoint(location: CGPoint(x: 200, y: y), timeOffset: Double(index), size: CGSize(width: 12, height: 12),
                          opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        let drawing = PKDrawing(strokes: [PKStroke(ink: PKInk(.pen, color: .black),
                                                 path: PKStrokePath(controlPoints: points, creationDate: Date()))])
        source = Entry(); source.ink = drawing.dataRepresentation()
        let native = PDFDocument(data: try GoodnotesExport.pdf(entry: source, theme: .fieldJournal))!
        precondition(native.pageCount == 2 && pixels(native, 1) != pixels(blank, 0), "Mac PDF export must include iPhone handwriting")
        source.ink = JournalInkPageClear.pencil(drawing, in: band).dataRepresentation()
        let nativeCleared = PDFDocument(data: try GoodnotesExport.pdf(entry: source, theme: .fieldJournal))!
        precondition(pixels(nativeCleared, 0) == pixels(blank, 0), "Native clear must remove ink only inside the selected band")
        precondition(pixels(nativeCleared, 1) == pixels(native, 1), "Native masks must preserve the adjacent band's appearance")
        try native.dataRepresentation()!.write(to: temporary.appendingPathComponent("native-ink-overflow.pdf"))
    }

    @MainActor static func checkImageTextFlow(imageData: Data, temporary: URL) throws {
        let text = String(repeating: "Observations follow the river beside the photograph and continue on the next available ruled line. ", count: 60)
        func photo(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> JournalImage {
            var image = JournalImage(data: imageData)
            image.x = x; image.y = y; image.width = width; image.height = height
            return image
        }
        let cases = [
            [photo(60, 80, 250, 150)],
            [photo(320, 80, 260, 150)],
            [photo(225, 80, 160, 150)],
            [photo(12, 80, 576, 170)],
            [photo(60, 80, 180, 200), photo(280, 100, 230, 160)],
            [photo(200, 690, 260, 180)]
        ]
        for (index, images) in cases.enumerated() {
            let layout = RuledTextLayout(text: text, roles: [], images: images)
            let range = layout.manager.glyphRange(for: layout.container)
            var beside = false
            var below = false
            var above = false
            var left = false
            var right = false
            layout.manager.enumerateLineFragments(forGlyphRange: range) { rect, used, _, glyphs, _ in
                let baseline = rect.minY + layout.manager.location(forGlyphAt: glyphs.location).y + JournalTypography.topInset
                let row = (baseline - TrailLayout.firstRuleY) / TrailLayout.lineHeight
                precondition(abs(row - row.rounded()) < 0.01, "Image wrapping must preserve ruled baselines: case \(index), baseline \(baseline)")
                for image in images {
                    let photoRect = CGRect(x: image.x - TrailLayout.textLeading, y: image.y - TrailLayout.textTop,
                                           width: image.width, height: image.height)
                    precondition(!used.intersects(photoRect), "Typed text must not overlap photos: case \(index), \(used), \(photoRect)")
                    if used.minY < photoRect.maxY && used.maxY > photoRect.minY { beside = true }
                    if used.minY >= photoRect.maxY { below = true }
                    if used.minY == 0 && used.minX == 0 && rect.width == TrailLayout.textWidth { above = true }
                    if used.minY >= photoRect.minY && used.maxY <= photoRect.maxY {
                        if used.maxX <= photoRect.minX { left = true }
                        if used.minX >= photoRect.maxX { right = true }
                    }
                }
            }
            if index < 3 { precondition(beside && below, "Text must flow beside and below the image") }
            if index < 5 { precondition(above, "Text above the image must retain the full paper width: case \(index)") }
            if index == 0 { precondition(right, "A left photo must leave room to type on the right") }
            if index == 1 { precondition(left, "A right photo must leave room to type on the left") }
            precondition(layout.manager.characterRange(forGlyphRange: range, actualGlyphRange: nil).length == (text as NSString).length)
            var note = Entry()
            note.title = "Image wrapping \(index + 1)"
            note.bodyText = String(text.prefix(1100))
            note.images = images
            try GoodnotesExport.pdf(entry: note, theme: .fieldJournal)
                .write(to: temporary.appendingPathComponent("image-text-flow-\(index + 1).pdf"))
        }
        let layout = RuledTextLayout(text: text, roles: [], images: cases[0])
        let wrappedHeight = layout.manager.usedRect(for: layout.container).height
        layout.updateImages(cases[1])
        layout.manager.ensureLayout(for: layout.container)
        layout.manager.enumerateLineFragments(forGlyphRange: layout.manager.glyphRange(for: layout.container)) { rect, _, _, _, _ in
            if rect.minY == 96 { precondition(rect.minX == 0, "Moving an image must reflow existing text to the available side") }
        }
        layout.updateImages([])
        layout.manager.ensureLayout(for: layout.container)
        precondition(layout.manager.usedRect(for: layout.container).height < wrappedHeight, "Deleting an image must reclaim its text space")

        var body = ""
        var styles: [JournalParagraphRole] = []
        var role = JournalParagraphRole.body
        let parent = JournalTypingView(text: .init(get: { body }, set: { body = $0 }),
                                       roles: .init(get: { styles }, set: { styles = $0 }),
                                       role: .init(get: { role }, set: { role = $0 }), images: cases[0], save: {})
        let coordinator = JournalTextCoordinator(parent)
        coordinator.layout = RuledTextLayout(text: "", roles: [], images: cases[0])
        let view = NSTextView(frame: .zero, textContainer: coordinator.layout!.container)
        coordinator.placeCaret(on: view, at: CGPoint(x: 400, y: 330))
        precondition(body.contains("\n"), "Clicking an empty ruled row must create a persistent typing position")
        let reopened = RuledTextLayout(text: body + "Observation", roles: styles, images: cases[0])
        let caret = reopened.manager.lineFragmentRect(forGlyphAt: reopened.manager.numberOfGlyphs - 1, effectiveRange: nil)
        precondition(caret.minY == 320, "Reopening must preserve the clicked row")
        view.delegate = coordinator
        let emptyRows = body
        view.insertText("Observation", replacementRange: NSRange(location: (body as NSString).length, length: 0))
        precondition(body == emptyRows + "Observation", "Typing must update the persisted text")
        view.setSelectedRange(NSRange(location: (emptyRows as NSString).length, length: 11))
        view.deleteBackward(nil)
        precondition(body == emptyRows, "Selected text must be deletable in the native editor")
        body = ""; styles = []
        coordinator.update(parent, view: view)
        precondition(view.string.isEmpty, "Clearing text must also clear the live native editor")
        var inkOnly = Entry()
        inkOnly.desktopInk = [InkStroke(points: [InkPoint(x: 60, y: 1100)])]
        precondition(JournalPagination.slices(for: inkOnly.pages).count == 2,
                     "Existing ink below the first sheet must appear on a continuation")

        let styled = RuledTextLayout(text: "River journal\nAlong the riverbank\n" + String(text.prefix(200)) + "\n" + String(text.prefix(300)),
                                    roles: [.title, .subtitle, .quote, .body], images: cases[2])
        styled.manager.enumerateLineFragments(forGlyphRange: styled.manager.glyphRange(for: styled.container)) { rect, used, _, glyphs, _ in
            let baseline = rect.minY + styled.manager.location(forGlyphAt: glyphs.location).y + TrailLayout.textTop
            let row = (baseline - TrailLayout.firstRuleY) / TrailLayout.lineHeight
            precondition(abs(row - row.rounded()) < 0.01, "All paragraph presets must keep ruled baselines around images")
            let image = cases[2][0]
            precondition(!used.intersects(CGRect(x: image.x - TrailLayout.textLeading, y: image.y - TrailLayout.textTop,
                                                 width: image.width, height: image.height)))
        }
    }

    @MainActor static func checkIdentitySignatures() throws {
        let privateKey = SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048] as CFDictionary, nil)!
        let publicKey = SecKeyCopyPublicKey(privateKey)!
        let encoded = SecKeyCopyExternalRepresentation(publicKey, nil)! as Data
        func readDER(_ data: Data, _ cursor: inout Int) -> Data {
            cursor += 1
            var length = Int(data[cursor]); cursor += 1
            if length & 128 != 0 {
                let count = length & 127; length = 0
                for _ in 0..<count { length = (length << 8) | Int(data[cursor]); cursor += 1 }
            }
            let result = data.subdata(in: cursor..<(cursor + length)); cursor += length
            return result
        }
        var cursor = 0
        let sequence = readDER(encoded, &cursor)
        cursor = 0
        var modulus = readDER(sequence, &cursor)
        while modulus.count > 1 && modulus.first == 0 { modulus.removeFirst() }
        let exponent = readDER(sequence, &cursor)
        let keys: [[String: Any]] = [["kid": "fixture", "kty": "RSA", "n": ChatGPTConnection.base64url(modulus), "e": ChatGPTConnection.base64url(exponent)]]
        let header = ChatGPTConnection.base64url(try JSONSerialization.data(withJSONObject: ["alg": "RS256", "kid": "fixture"]))
        let payload = ChatGPTConnection.base64url(try JSONSerialization.data(withJSONObject: [
            "iss": "https://auth.openai.com", "aud": "humantrail-test", "sub": "fixture-account",
            "nonce": "fixture-nonce", "exp": Date().addingTimeInterval(600).timeIntervalSince1970
        ]))
        let message = header + "." + payload
        let signature = SecKeyCreateSignature(privateKey, .rsaSignatureMessagePKCS1v15SHA256, Data(message.utf8) as CFData, nil)! as Data
        let token = message + "." + ChatGPTConnection.base64url(signature)
        let claims = try ChatGPTConnection.verifyIdentity(token, clientID: "humantrail-test", nonce: "fixture-nonce", keys: keys)
        precondition(claims["sub"] as? String == "fixture-account")
        for (clientID, nonce) in [("wrong-client", "fixture-nonce"), ("humantrail-test", "wrong-nonce")] {
            do {
                _ = try ChatGPTConnection.verifyIdentity(token, clientID: clientID, nonce: nonce, keys: keys)
                preconditionFailure("Incorrect audience or nonce must be rejected")
            } catch {}
        }
        do {
            _ = try ChatGPTConnection.verifyIdentity(message + "." + ChatGPTConnection.base64url(Data(repeating: 0, count: signature.count)),
                                                   clientID: "humantrail-test", nonce: "fixture-nonce", keys: keys)
            preconditionFailure("Invalid signatures must be rejected")
        } catch {}
    }
}
