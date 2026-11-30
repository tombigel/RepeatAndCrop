import SwiftUI

/// Placeholder window until the layout engine and the UX are built.
struct ContentView: View {
    var body: some View {
        VStack(spacing: 12) {
            Text("Repeat & Crop")
                .font(.largeTitle)
                .bold()
            Text("Fill a sheet with your artwork, add bleed and crop marks, export a print-ready PDF.")
                .multilineTextAlignment(.center)
                .foregroundColor(.secondary)
            Text("Version \(AppVersion.string). The layout engine is not built yet.")
                .font(.footnote)
                .foregroundColor(.secondary)
        }
        .padding(40)
        .frame(minWidth: 520, minHeight: 320)
    }
}
