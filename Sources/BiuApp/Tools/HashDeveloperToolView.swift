import BiuCore
import SwiftUI

private enum HashMode: String, CaseIterable, Identifiable {
  case digest
  case hmac

  var id: String { rawValue }

  var title: LocalizedStringKey {
    switch self {
    case .digest: return "Digest"
    case .hmac: return "HMAC"
    }
  }
}

struct HashDeveloperToolView: View {
  @State private var mode: HashMode = .digest
  @State private var digestAlgorithm: HashAlgorithm = .sha256
  @State private var hmacAlgorithm: HMACAlgorithm = .sha256
  @State private var input = ""
  @State private var key = ""
  @State private var output = ""
  @State private var selectedFile: URL?
  @State private var isFileImporterPresented = false
  @State private var status: DeveloperStatusMessage?
  @State private var isError = false

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      DeveloperToolHeader(
        title: "Hash / HMAC",
        description: "Generate compatibility digests or keyed signatures locally.",
        systemImage: "number")

      DeveloperToolControlBar {
        HStack(spacing: 10) {
          Picker("Mode", selection: $mode) {
            ForEach(HashMode.allCases) { mode in
              Text(mode.title).tag(mode)
            }
          }
          .pickerStyle(.segmented)
          .frame(width: 190)

          if mode == .digest {
            DeveloperMenuPicker(
              title: "Algorithm",
              selection: $digestAlgorithm,
              options: HashAlgorithm.allCases,
              width: 150
            ) { Text($0.displayName) }
          } else {
            DeveloperMenuPicker(
              title: "Algorithm",
              selection: $hmacAlgorithm,
              options: HMACAlgorithm.allCases,
              width: 156
            ) { Text($0.displayName) }
          }

          Button("Open file", systemImage: "folder") {
            isFileImporterPresented = true
          }
          .fixedSize(horizontal: true, vertical: false)
          .disabled(mode == .hmac)

          if let selectedFile {
            Text(selectedFile.lastPathComponent)
              .foregroundStyle(.secondary)
              .lineLimit(1)
              .truncationMode(.middle)
              .layoutPriority(1)
          }

          Spacer(minLength: 12)

          Button("Run", systemImage: "play.fill", action: run)
            .buttonStyle(.borderedProminent)
            .fixedSize(horizontal: true, vertical: false)
          Button("Copy output", systemImage: "doc.on.doc") {
            copyDeveloperText(output)
          }
          .fixedSize(horizontal: true, vertical: false)
        }
      }

      HStack(alignment: .top, spacing: 12) {
        DeveloperTextEditor(title: "Text input", text: $input)
        VStack(alignment: .leading, spacing: 8) {
          if mode == .hmac {
            SecureField("HMAC secret (never saved)", text: $key)
              .textFieldStyle(.roundedBorder)
          }
          DeveloperTextEditor(title: "Output", text: $output, isEditable: false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      DeveloperStatusView(message: status, isError: isError)
    }
    .padding(22)
    .onChange(of: mode) { _, newMode in
      guard newMode == .hmac, selectedFile != nil else { return }
      selectedFile = nil
      status = .localized(DeveloperToolStrings.fileSelectionClearedForHMAC)
      isError = false
    }
    .fileImporter(
      isPresented: $isFileImporterPresented,
      allowedContentTypes: [.data],
      allowsMultipleSelection: false
    ) { result in
      switch result {
      case .success(let urls):
        selectedFile = urls.first
        status = selectedFile.map { .verbatim("Selected \($0.lastPathComponent).") }
        isError = false
      case .failure(let error):
        status = .verbatim(error.localizedDescription)
        isError = true
      }
    }
  }

  private func run() {
    do {
      if let selectedFile, mode == .digest {
        output = try HashDeveloperTools.digestFile(at: selectedFile, algorithm: digestAlgorithm)
        status = .localized(DeveloperToolStrings.fileDigestGenerated)
      } else {
        let data = Data(input.utf8)
        if mode == .digest {
          output = HashDeveloperTools.digest(data, algorithm: digestAlgorithm)
          status = .localized(DeveloperToolStrings.digestGenerated)
        } else {
          guard !key.isEmpty else {
            throw DeveloperToolError.unsupported("An HMAC secret is required.")
          }
          output = HashDeveloperTools.hmac(data, key: Data(key.utf8), algorithm: hmacAlgorithm)
          status = .localized(DeveloperToolStrings.hmacGenerated)
        }
      }
      isError = false
    } catch {
      output = ""
      status = .verbatim(error.localizedDescription)
      isError = true
    }
  }
}
