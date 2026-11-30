# Security

Repeat & Crop opens files other people make (images, PDFs, SVGs, project files), so it treats every input as untrusted. The rules all implementations follow are in [spec/SPEC.md §13](https://github.com/tombigel/repeat-and-crop-spec/blob/main/SPEC.md#13-security-requirements). In short: size limits on every input, no scripts or actions from SVG or PDF, no network access, project paths can't escape the project's folder, output only where you choose.

The app makes no network connections. Releases are signed with a Developer ID and notarized by Apple.

## Reporting a problem

Please report security issues privately through GitHub's **Report a vulnerability** button on this repository (Security tab), not in a public issue. You'll get a reply within a week.
