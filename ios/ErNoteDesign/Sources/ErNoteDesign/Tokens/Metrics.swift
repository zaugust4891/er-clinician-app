import SwiftUI

/// Spacing, radii, control sizes and line widths, in points.
public enum Metrics {
    public enum Space {
        public static let hair: CGFloat = 2
        public static let xs: CGFloat = 4
        public static let sm: CGFloat = 8
        public static let md: CGFloat = 12
        public static let lg: CGFloat = 16
        public static let xl: CGFloat = 24
        public static let xxl: CGFloat = 32
        public static let xxxl: CGFloat = 48
    }

    /// The space between the screen edge and content.
    public static let gutter: CGFloat = 16

    /// Low and machined. Nothing is pill-shaped.
    public enum Radius {
        public static let chip: CGFloat = 4
        public static let field: CGFloat = 6
        public static let control: CGFloat = 8
        public static let card: CGFloat = 10
        public static let sheet: CGFloat = 14
    }

    /// Minimum heights. Text may make a control taller; nothing makes it shorter.
    public enum Control {
        /// The floor for anything tappable.
        public static let minimum: CGFloat = 44
        /// Primary actions.
        public static let primary: CGFloat = 52
        /// Record and Pause.
        public static let hero: CGFloat = 60
    }

    public enum Row {
        public static let minimum: CGFloat = 56
    }

    public enum Stroke {
        public static let hairline: CGFloat = 1
        /// The active card and the selected segment.
        public static let emphasis: CGFloat = 2
    }
}
