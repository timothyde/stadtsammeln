import SwiftUI
import UIKit

/// Verkleinert das Sackfoto und macht daraus ein JPEG ohne Metadaten:
/// das neu gezeichnete Bild trägt weder Ort noch Gerät noch Zeit.
enum PhotoProcessor {
  static let maxSide: CGFloat = 1280
  static let maxBytes = 900_000

  static func jpeg(from image: UIImage) -> Data? {
    let size = image.size
    let scale = min(1, maxSide / max(size.width, size.height))
    let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    let redrawn = UIGraphicsImageRenderer(size: target, format: format).image { _ in
      image.draw(in: CGRect(origin: .zero, size: target))
    }
    var quality: CGFloat = 0.75
    var data = redrawn.jpegData(compressionQuality: quality)
    while let d = data, d.count > maxBytes, quality > 0.3 {
      quality -= 0.1
      data = redrawn.jpegData(compressionQuality: quality)
    }
    return data
  }

  /// Im Simulator gibt es keine Kamera: ein erkennbares Ersatzbild.
  static func simulatorPlaceholder() -> UIImage {
    // Quer wie der Rahmen im Fotoschritt, damit beim Zuschneiden nichts abgeschnitten wird.
    let size = CGSize(width: 1280, height: 1080)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
      UIColor(hex: "#26215C").setFill()
      ctx.fill(CGRect(origin: .zero, size: size))
      UIColor(hex: "#7F77DD").setFill()
      let bag = UIBezierPath(roundedRect: CGRect(x: 490, y: 220, width: 300, height: 400), cornerRadius: 50)
      bag.fill()
      let text = "Ersatzfoto\nSimulator" as NSString
      let style = NSMutableParagraphStyle()
      style.alignment = .center
      text.draw(in: CGRect(x: 0, y: 680, width: size.width, height: 200), withAttributes: [
        .font: UIFont.systemFont(ofSize: 64, weight: .bold),
        .foregroundColor: UIColor.white,
        .paragraphStyle: style,
      ])
    }
  }

  /// Im Simulator gibt es nur eine simulierte Kamera ohne Bild, dort nehmen wir das Ersatzfoto.
  static var hasCamera: Bool {
    #if targetEnvironment(simulator)
    return false
    #else
    return UIImagePickerController.isSourceTypeAvailable(.camera)
    #endif
  }
}

/// Kamera ohne Galerie: das Foto muss jetzt entstehen.
struct CameraPicker: UIViewControllerRepresentable {
  let onImage: (UIImage) -> Void
  let onCancel: () -> Void

  func makeUIViewController(context: Context) -> UIImagePickerController {
    let picker = UIImagePickerController()
    picker.sourceType = .camera
    picker.cameraCaptureMode = .photo
    picker.allowsEditing = false
    picker.delegate = context.coordinator
    return picker
  }

  func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    let parent: CameraPicker
    init(_ parent: CameraPicker) { self.parent = parent }

    func imagePickerController(_ picker: UIImagePickerController,
                               didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
      if let image = info[.originalImage] as? UIImage { parent.onImage(image) } else { parent.onCancel() }
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.onCancel() }
  }
}
