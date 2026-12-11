# HumanTrail UI rules

- Read `DESIGN.md` before changing app UI, typography, colors or layout.
- `AppDesign.swift` is the shared source for fonts, palette colors and reusable layout values. Add a named value there before introducing a new reusable style.
- Use Helvetica Neue for app interface text, preserving its regular, medium, bold and italic roles. Typed journal paragraphs use the bundled Courier Prime faces. SF Symbols and system-owned controls follow the platform.
- Keep the editor focused on the paper: one compact toolbar, a visible new-note action, and details/settings in popovers. Preserve accessible labels and compact touch targets.
- Preserve the fixed journal presets and shared ruled baselines. Editing, image placement and PDF export must use the same paper coordinates.
- For font or paper-geometry changes, run the font/baseline/export checks described in `README.md` and visually inspect the resulting PDFs. Verify affected Mac and iOS targets build.

## GitHub updates

- The user has authorized automatic commits and pushes to `BhargavasRamus/HumanLink` (public). Finish relevant checks, commit completed project changes, and push to `origin` as part of the work without asking for another confirmation.
- Keep credentials, personal journal data, build caches and temporary files out of Git. Preserve concurrent edits, use normal fast-forward updates, and report the published commit and any actual blocker.
