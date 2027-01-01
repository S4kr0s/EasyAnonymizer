import CoreGraphics
import Foundation

/// Where the pictures of a PDF page are and how sharp they really are. A small photo on a page holds more than the page shows at normal size.
final class PDFPhotos {
    struct Photo { var place: CGRect, pixels: CGSize }     // in the page's own space
    private(set) var photos: [Photo] = []
    private var matrix = CGAffineTransform.identity, stack: [CGAffineTransform] = [], depth = 0

    static func find(_ page: CGPDFPage) -> [Photo] {
        let f = PDFPhotos(), stream = CGPDFContentStreamCreateWithPage(page); defer { CGPDFContentStreamRelease(stream) }
        f.scan(stream); return f.photos
    }
    private func scan(_ stream: CGPDFContentStreamRef) {
        guard depth < 6, let table = CGPDFOperatorTableCreate() else { return }; defer { CGPDFOperatorTableRelease(table) }
        CGPDFOperatorTableSetCallback(table, "q") { _, i in let f = PDFPhotos.of(i); f.stack.append(f.matrix) }
        CGPDFOperatorTableSetCallback(table, "Q") { _, i in let f = PDFPhotos.of(i); f.matrix = f.stack.popLast() ?? .identity }
        CGPDFOperatorTableSetCallback(table, "cm") { s, i in
            var v = [CGPDFReal](repeating: 0, count: 6); for k in (0..<6).reversed() { guard CGPDFScannerPopNumber(s, &v[k]) else { return } }
            let f = PDFPhotos.of(i); f.matrix = CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5]).concatenating(f.matrix)
        }
        CGPDFOperatorTableSetCallback(table, "Do") { s, i in
            let f = PDFPhotos.of(i), content = CGPDFScannerGetContentStream(s); var name: UnsafePointer<CChar>?
            guard CGPDFScannerPopName(s, &name), let name, let object = CGPDFContentStreamGetResource(content, "XObject", name) else { return }
            var x: CGPDFStreamRef?; guard CGPDFObjectGetValue(object, .stream, &x), let x, let d = CGPDFStreamGetDictionary(x) else { return }
            var kind: UnsafePointer<CChar>?; CGPDFDictionaryGetName(d, "Subtype", &kind); let k = kind.map { String(cString: $0) }
            if k == "Image" { var w: CGPDFInteger = 0, h: CGPDFInteger = 0; CGPDFDictionaryGetInteger(d, "Width", &w); CGPDFDictionaryGetInteger(d, "Height", &h); if w > 40, h > 40, f.photos.count < 200 { f.photos.append(Photo(place: CGRect(x: 0, y: 0, width: 1, height: 1).applying(f.matrix), pixels: CGSize(width: w, height: h))) } }
            else if k == "Form" {
                var own = CGAffineTransform.identity, a: CGPDFArrayRef?
                if CGPDFDictionaryGetArray(d, "Matrix", &a), let a { var v = [CGPDFReal](repeating: 0, count: 6); for n in 0..<6 { CGPDFArrayGetNumber(a, n, &v[n]) }; own = CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5]) }
                var r: CGPDFDictionaryRef?; CGPDFDictionaryGetDictionary(d, "Resources", &r); guard let r else { return }
                let old = f.matrix, saved = f.stack; f.matrix = own.concatenating(old); f.depth += 1
                let inner = CGPDFContentStreamCreateWithStream(x, r, content); f.scan(inner); CGPDFContentStreamRelease(inner); f.depth -= 1; f.matrix = old; f.stack = saved
            }
        }
        let scanner = CGPDFScannerCreate(stream, table, Unmanaged.passUnretained(self).toOpaque()); CGPDFScannerScan(scanner); CGPDFScannerRelease(scanner)
    }
    private static func of(_ i: UnsafeMutableRawPointer?) -> PDFPhotos { Unmanaged<PDFPhotos>.fromOpaque(i!).takeUnretainedValue() }
}
