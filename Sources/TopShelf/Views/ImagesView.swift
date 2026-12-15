import AppKit
import SwiftUI

/// Images tab: pick what should happen on the left, drop images on the right.
struct ImagesView: View {
    @ObservedObject var model: ImageToolsModel

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            options.frame(width: 232)
            Rectangle().fill(Color.white.opacity(0.08)).frame(width: 1)
            results.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Options

    private var options: some View {
        VStack(alignment: .leading, spacing: 9) {
            Toggle(isOn: $model.options.removeBackground) {
                Label("Remove background", systemImage: "person.and.background.dotted")
                    .font(.system(size: 12, weight: .medium))
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            optionRow("Format") {
                Picker("", selection: $model.options.format) {
                    ForEach(OutputFormat.available) { format in
                        Text(format.label).tag(format)
                    }
                }
            }
            optionRow("Max size") {
                Picker("", selection: $model.options.maxDimension) {
                    ForEach(ImageOptions.dimensionChoices, id: \.self) { pixels in
                        Text(pixels == 0 ? "Original" : "\(pixels) px").tag(pixels)
                    }
                }
            }
            optionRow("File size") {
                Picker("", selection: $model.options.targetKB) {
                    ForEach(ImageOptions.sizeChoices, id: \.self) { kilobytes in
                        Text(kilobytes == 0 ? "No limit" : "Under \(Self.bytes(kilobytes * 1000))").tag(kilobytes)
                    }
                }
            }
            optionRow("Quality") {
                Slider(value: $model.options.quality, in: 0.3...1.0)
                    .controlSize(.small)
                Text("\(Int(model.options.quality * 100))")
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(Theme.secondary)
                    .frame(width: 24, alignment: .trailing)
            }

            Spacer(minLength: 0)
            HStack(spacing: 6) {
                PillButton(title: "Choose…", symbol: "folder", action: model.chooseFiles)
                PillButton(title: "Paste", symbol: "doc.on.clipboard", action: model.pasteFromClipboard)
            }
        }
    }

    private func optionRow<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(Theme.secondary)
                .frame(width: 58, alignment: .leading)
            content()
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .controlSize(.small)
        .frame(height: 22)
    }

    // MARK: - Results

    @ViewBuilder private var results: some View {
        if model.jobs.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(Theme.tertiary)
                Text("Drop images on the notch")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.secondary)
                Text("They're converted with the options on the left and saved beside the original.")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.tertiary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.16), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
            )
        } else {
            VStack(spacing: 6) {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 4) {
                        ForEach(model.jobs) { job in
                            JobRow(job: job, model: model)
                        }
                    }
                }
                HStack(spacing: 6) {
                    Text("Drag a finished image out to use it anywhere")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.tertiary)
                    Spacer()
                    PillButton(title: "Run again", symbol: "arrow.clockwise", action: model.rerunAll)
                        .help("Re-apply the current options to every image")
                    PillButton(title: "Clear", action: model.clear)
                }
            }
        }
    }

    static func bytes(_ count: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(count), countStyle: .file)
    }
}

private struct JobRow: View {
    let job: ImageJob
    let model: ImageToolsModel

    var body: some View {
        let row = HStack(spacing: 9) {
            Group {
                if let thumbnail = job.thumbnail {
                    Image(nsImage: thumbnail).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Theme.cardStrong
                }
            }
            .frame(width: 34, height: 34)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

            VStack(alignment: .leading, spacing: 1) {
                Text(job.outputURL?.lastPathComponent ?? job.source.lastPathComponent)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                status
            }
            Spacer(minLength: 4)
            if job.outputURL != nil {
                IconButton(symbol: "doc.on.doc", size: 11, tint: Theme.secondary, help: "Copy") { model.copy(job) }
                IconButton(symbol: "magnifyingglass", size: 11, tint: Theme.secondary, help: "Show in Finder") { model.reveal(job) }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 9, style: .continuous))

        if let url = job.outputURL {
            row.onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        } else {
            row
        }
    }

    @ViewBuilder private var status: some View {
        switch job.state {
        case .working:
            HStack(spacing: 5) {
                ProgressView().controlSize(.mini)
                Text("Working…")
            }
            .font(.system(size: 10))
            .foregroundStyle(Theme.secondary)
        case .done(_, let size):
            let saved = job.sourceBytes > 0 ? 100 - Int(Double(size) / Double(job.sourceBytes) * 100) : 0
            HStack(spacing: 4) {
                Text("\(ImagesView.bytes(job.sourceBytes)) → \(ImagesView.bytes(size))")
                if saved > 0 {
                    Text("−\(saved)%").foregroundStyle(Theme.success)
                }
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(Theme.secondary)
        case .failed(let message):
            Text(message)
                .font(.system(size: 10))
                .foregroundStyle(Theme.danger)
                .lineLimit(1)
        }
    }
}
