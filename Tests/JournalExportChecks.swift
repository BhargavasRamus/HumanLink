import AppKit
import PDFKit
import Security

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
            precondition(pdf.pageCount == 1 && pdf.string?.contains("What do you want to find out?") == true)
            let name = theme == .fieldJournal ? "HumanTrail-Field-Journal.pdf" : "HumanTrail-Expedition-Desk.pdf"
            try data.write(to: output.appendingPathComponent(name))
        }
        let sample = try GoodnotesExport.pdf(entry: note, theme: .fieldJournal)
        let samplePDF = PDFDocument(data: sample)!
        precondition(samplePDF.pageCount == 1 && samplePDF.string?.contains(note.title) == true)
        precondition(samplePDF.string?.contains(note.question) == true)
        try sample.write(to: temporary.appendingPathComponent("inline-images-sample.pdf"))
        let after = try JSONEncoder().encode(note)
        let beforeObject = try JSONSerialization.jsonObject(with: before) as! NSDictionary
        let afterObject = try JSONSerialization.jsonObject(with: after) as! NSDictionary
        precondition(beforeObject == afterObject, "Export must not mutate the original note")

        note.title = "Notes / on: water?"
        precondition(!GoodnotesExport.filename(entry: note, theme: .fieldJournal).contains("/"))
        note.question = Array(repeating: "A long question should wrap completely without losing any words.", count: 30).joined(separator: " ") + " FINAL QUESTION MARKER"
        let longPDF = PDFDocument(data: try GoodnotesExport.pdf(entry: note, theme: .expeditionDesk))!
        try longPDF.dataRepresentation()!.write(to: temporary.appendingPathComponent("long-text-sample.pdf"))
        let longText = longPDF.string?.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        precondition(longText?.contains("FINAL QUESTION MARKER") == true, "Long text must not be clipped")
        precondition(JournalTypography.pageHeight(for: String(repeating: "Wrapped typed text. ", count: 500)) > 740)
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
        for role in JournalParagraphRole.allCases {
            let font = JournalTypography.attributes(for: role)[.font] as! NSFont
            precondition(font.familyName == "Helvetica Neue" && font.pointSize == role.size,
                         "Journal presets must use Helvetica Neue at their fixed sizes")
        }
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
        print("Passed: image layout, styled strokes, typed text, group storage, migrations, PDF content, AI group validation, signed identity checks and OAuth callback state.")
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
