import AppKit
import PDFKit

@MainActor
public enum PDFFormTemplate: String, CaseIterable {
    case contact = "Contact form"
    case application = "Application form"
    case expenses = "Expense report"

    public func makePage() throws -> PDFPage {
        let sheet = CGRect(x: 0, y: 0, width: 612, height: 792)
        var fields = [CGRect]()
        let data = try PDFVectorPage.write(sheet) { context in
            func label(_ text: String, _ x: CGFloat, _ y: CGFloat, size: CGFloat = 11) {
                let line = NSAttributedString(string: text, attributes: [
                    .font: NSFont.boldSystemFont(ofSize: size),
                    .foregroundColor: NSColor(red: 0.1, green: 0.2, blue: 0.3, alpha: 1)
                ])
                context.textPosition = CGPoint(x: x, y: y)
                CTLineDraw(CTLineCreateWithAttributedString(line), context)
            }
            func field(_ rect: CGRect) {
                context.setStrokeColor(gray: 0.65, alpha: 1)
                context.setLineWidth(0.6)
                context.stroke(rect)
                fields.append(rect.insetBy(dx: 3, dy: 3))
            }
            label(rawValue, 48, 714, size: 25)
            let labels: [String]
            switch self {
            case .contact: labels = ["Full name", "Email", "Phone", "Address", "Notes"]
            case .application: labels = ["Full name", "Email", "Phone", "Position", "Qualifications", "Experience", "Additional information"]
            case .expenses: labels = ["Submitted by", "Reporting period"]
            }
            var y: CGFloat = 662
            for name in labels {
                label(name, 48, y)
                let height: CGFloat = name == labels.last && self != .expenses ? 124 : 34
                field(CGRect(x: 48, y: y - height - 9, width: 516, height: height))
                y -= height + 42
            }
            if self == .expenses {
                for (title, x, width) in [("Date", 48, 104), ("Description", 152, 300), ("Amount", 452, 112)] {
                    label(title, CGFloat(x), y)
                    for row in 1...12 {
                        field(CGRect(x: CGFloat(x), y: y - 10 - CGFloat(row * 34), width: CGFloat(width), height: 34))
                    }
                }
            }
        }
        let page = try PDFVectorPage.page(data)
        for rect in fields {
            let field = PDFAnnotation(bounds: rect, forType: .widget, withProperties: nil)
            field.widgetFieldType = .text
            field.fieldName = UUID().uuidString
            field.font = .systemFont(ofSize: 12)
            field.isMultiline = rect.height > 34
            field.backgroundColor = .clear
            page.addAnnotation(field)
        }
        return page
    }
}
