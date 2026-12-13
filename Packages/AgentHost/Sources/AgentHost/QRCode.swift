import CoreGraphics
import CoreImage
import Foundation

/// The pairing QR code (UX M3), drawn crisp at any size.
public enum QRCode {
    /// A black-on-white image with `scale` pixels per module and a quiet zone.
    public static func image(for text: String, scale: Int = 10) -> CGImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: CGFloat(scale), y: CGFloat(scale)))
        return CIContext(options: [.useSoftwareRenderer: true]).createCGImage(scaled, from: scaled.extent)
    }
}
