import AppKit

enum AnnotationTool: CaseIterable {
    case rectangle
    case ellipse
    case arrow
    case pen
    case mosaic
    case text

    var title: String {
        switch self {
        case .rectangle: return "矩形"
        case .ellipse: return "圆形"
        case .arrow: return "箭头"
        case .pen: return "画笔"
        case .mosaic: return "打码"
        case .text: return "文字"
        }
    }

    var symbolName: String {
        switch self {
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .arrow: return "arrow.up.right"
        case .pen: return "pencil.tip"
        case .mosaic: return "checkerboard.rectangle"
        case .text: return "textformat"
        }
    }
}

struct AnnotationStyle {
    var color: NSColor = .systemRed
    var lineWidth: CGFloat = 4
    var fontSize: CGFloat = 28
}

enum AnnotationItem {
    case rectangle(CGRect, AnnotationStyle)
    case ellipse(CGRect, AnnotationStyle)
    case arrow(CGPoint, CGPoint, AnnotationStyle)
    case pen([CGPoint], AnnotationStyle)
    case mosaic([CGPoint], CGFloat)
    case text(String, CGPoint, AnnotationStyle)
}
