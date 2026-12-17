import CoreGraphics

extension StampLibrary {
    static let musicStamps: [Stamp] = [
        .music("flat", "Flat", .bravura, "\u{E260}", scale: 0.984, offset: CGPoint(x: -0.0005, y: 0), horizontalScale: 0.81),
        .music("sharp", "Sharp", .bravura, "\u{E262}", scale: 0.9949, offset: CGPoint(x: 0.0, y: -0.0069)),
        .music("natural", "Natural", .bravura, "\u{E261}", scale: 0.9949, offset: CGPoint(x: 0.0, y: -0.0104)),
        .music("doubleFlat", "Double Flat", .bravura, "\u{E264}", scale: 0.9949, offset: CGPoint(x: 0.0, y: -0.0035)),
        .music("doubleSharp", "Double Sharp", .bravura, "\u{E263}", scale: 0.9949, offset: CGPoint(x: 0.0, y: 0.0)),
        .music("digit0", "Digit 0", .bravura, "\u{E080}", scale: 0.8767, offset: CGPoint(x: 0.0, y: 0.0)),
        .music("digit1", "Digit 1", .bravura, "\u{E081}", scale: 0.8767, offset: CGPoint(x: 0.0035, y: 0.0035)),
        .music("digit2", "Digit 2", .bravura, "\u{E082}", scale: 0.8767, offset: CGPoint(x: 0.0, y: 0.0)),
        .music("digit3", "Digit 3", .bravura, "\u{E083}", scale: 0.8767, offset: CGPoint(x: 0.0, y: 0.0)),
        .music("digit4", "Digit 4", .bravura, "\u{E084}", scale: 0.8767, offset: CGPoint(x: 0.0, y: 0.0)),
        .music("digit5", "Digit 5", .bravura, "\u{E085}", scale: 0.8767, offset: CGPoint(x: 0.0035, y: 0.0)),
        .music("digit6", "Digit 6", .bravura, "\u{E086}", scale: 0.8767, offset: CGPoint(x: 0.0035, y: 0.0)),
        .music("digit7", "Digit 7", .bravura, "\u{E087}", scale: 0.8767, offset: CGPoint(x: 0.0, y: 0.0)),
        .music("digit8", "Digit 8", .bravura, "\u{E088}", scale: 0.8767, offset: CGPoint(x: 0.0, y: 0.0)),
        .music("digit9", "Digit 9", .bravura, "\u{E089}", scale: 0.8767, offset: CGPoint(x: 0.0035, y: 0.0)),
        .music("ppp", "Pianississimo", .bravura, "\u{E52A}", scale: 0.7587, offset: CGPoint(x: 0.0, y: -0.0069)),
        .music("pp", "Pianissimo", .bravura, "\u{E52B}", scale: 0.7587, offset: CGPoint(x: 0.0, y: -0.0069)),
        .music("p", "Piano", .bravura, "\u{E520}", scale: 0.7587, offset: CGPoint(x: 0.0, y: -0.0069)),
        .music("mp", "Mezzo Piano", .bravura, "\u{E52C}", scale: 0.7587, offset: CGPoint(x: 0.0104, y: 0.0278)),
        .music("mf", "Mezzo Forte", .bravura, "\u{E52D}", scale: 0.7587, offset: CGPoint(x: 0.0, y: -0.0069)),
        .music("f", "Forte", .bravura, "\u{E522}", scale: 0.7587, offset: CGPoint(x: -0.0069, y: -0.0069)),
        .music("ff", "Fortissimo", .bravura, "\u{E52F}", scale: 0.7587, offset: CGPoint(x: 0.0, y: -0.0069)),
        .music("fff", "Fortississimo", .bravura, "\u{E530}", scale: 0.7587, offset: CGPoint(x: -0.0035, y: -0.0069)),
        .music("sfz", "Sforzando", .bravura, "\u{E539}", scale: 0.8988, offset: CGPoint(x: 0.0174, y: 0.0139)),
        .music("staccato", "Staccato", .bravura, "\u{E4A2}", scale: 2.2321, offset: CGPoint(x: 0.0035, y: 0.0)),
        .music("staccatissimo", "Staccatissimo", .drawn, "wedge", scale: 1, offset: CGPoint(x: -0.0035, y: -0.0035)),
        .music("accent", "Accent", .bravura, "\u{E4A0}", scale: 1.5727, offset: CGPoint(x: -0.0035, y: 0.0)),
        .music("tenuto", "Tenuto", .bravura, "\u{E4A4}", scale: 1.1438, offset: CGPoint(x: 0.0, y: 0.0)),
        .music("marcato", "Marcato", .bravura, "\u{E4AC}", scale: 2.0345, offset: CGPoint(x: 0.0069, y: 0.0104)),
        .music("plus", "Plus", .bravura, "\u{E5E5}", scale: 1.4297, offset: CGPoint(x: 0.0, y: 0.0)),
        .music("thumb", "Thumb Position", .drawn, "thumb", scale: 1, offset: CGPoint(x: -0.0035, y: -0.0521)),
        .music("harmonic", "Harmonic", .bravura, "\u{E614}", scale: 1.0417, offset: CGPoint(x: 0.0, y: 0.0)),
        .music("fermata", "Fermata", .bravura, "\u{E4C0}", scale: 1.0118, offset: CGPoint(x: 0.0, y: 0.0139)),
        .music("upBow", "Up Bow", .bravura, "\u{E612}", scale: 0.8013, offset: CGPoint(x: -0.0104, y: 0.0035)),
        .music("downBow", "Down Bow", .bravura, "\u{E610}", scale: 1.1792, offset: CGPoint(x: 0.0, y: 0.0)),
        .music("trill", "Trill", .bravura, "\u{E566}", scale: 0.9579, offset: CGPoint(x: 0.0, y: 0.0035)),
        .music("shortTrill", "Short Trill", .bravura, "\u{E56C}", scale: 0.8131, offset: CGPoint(x: 0.0035, y: 0.0035)),
        .music("mordent", "Mordent", .bravura, "\u{E56D}", scale: 0.7896, offset: CGPoint(x: 0.0035, y: 0.0139)),
        .music("appoggiatura", "Appoggiatura", .leland, "\u{E562}", scale: 0.7265, offset: CGPoint(x: 0.0035, y: 0.0069)),
        .music("acciaccatura", "Acciaccatura", .leland, "\u{E560}", scale: 0.7265, offset: CGPoint(x: 0.0035, y: 0.0069)),
        .music("turn", "Turn", .bravura, "\u{E567}", scale: 1.2681, offset: CGPoint(x: 0.0, y: 0.0)),
        .music("turnSlash", "Turn with Line", .bravura, "\u{E569}", scale: 1.2681, offset: CGPoint(x: 0.0, y: 0.0)),
        .music("ottavaAlta", "8va", .ottava, "8va", scale: 0.3902, offset: CGPoint(x: -0.0139, y: -0.0035)),
        .music("ottavaBassa", "8vb", .ottava, "8vb", scale: 0.3786, offset: CGPoint(x: -0.0069, y: -0.0035)),
        .music("arpeggio", "Arpeggio", .drawn, "arpeggio", scale: 1, offset: CGPoint(x: 0.0, y: -0.0035)),
        .music("pedal", "Pedal", .bravura, "\u{E650}", scale: 0.7013, offset: CGPoint(x: -0.0104, y: -0.0069)),
        .music("pedalUp", "Pedal Up", .bravura, "\u{E655}", scale: 0.8488, offset: CGPoint(x: 0.0035, y: -0.0035)),
        .music("tremolo", "Tremolo", .bravura, "\u{E222}", scale: 0.8836, offset: CGPoint(x: 0.0, y: 0.0104)),
        .music("guitarP", "Finger p", .sans, "p", scale: 0.7067, offset: CGPoint(x: 0.0035, y: 0.0)),
        .music("guitarI", "Finger i", .sans, "i", scale: 0.7067, offset: CGPoint(x: 0.0, y: 0.0035)),
        .music("guitarM", "Finger m", .sans, "m", scale: 0.7067, offset: CGPoint(x: 0.0, y: 0.0)),
        .music("guitarA", "Finger a", .sans, "a", scale: 0.7067, offset: CGPoint(x: 0.0, y: 0.0)),
        .music("breath", "Breath Mark", .bravura, "\u{E4CE}", scale: 0.9167, offset: CGPoint(x: -0.0035, y: -0.0035)),
        .music("caesura", "Caesura", .bravura, "\u{E4D1}", scale: 0.9103, offset: CGPoint(x: 0.0, y: 0.0)),
        .music("whole", "Whole Note", .leland, "\u{E1D2}", scale: 1.117, offset: CGPoint(x: 0.0, y: 0.0174)),
        .music("dottedWhole", "Dotted Whole Note", .leland, "\u{E1D2}", scale: 1.117, offset: CGPoint(x: 0.1006, y: 0.0174), dot: CGPoint(x: 0.1184, y: 0.0028)),
        .music("half", "Half Note", .leland, "\u{E1D3}", scale: 0.9232, offset: CGPoint(x: -0.0382, y: -0.0104), horizontalScale: 0.9),
        .music("dottedHalf", "Dotted Half Note", .leland, "\u{E1D3}", scale: 0.9232, offset: CGPoint(x: 0.0357, y: -0.0104), dot: CGPoint(x: 0.0601, y: 0.0066)),
        .music("halfDown", "Half Note (Stem Down)", .leland, "\u{E1D4}", scale: 0.9232, offset: CGPoint(x: 0.0382, y: 0.0104)),
        .music("dottedHalfDown", "Dotted Half Note (Stem Down)", .leland, "\u{E1D4}", scale: 0.9232, offset: CGPoint(x: 0.1102, y: 0.0104), dot: CGPoint(x: 0.0562, y: 0.0166)),
        .music("quarter", "Quarter Note", .leland, "\u{E1D5}", scale: 0.9232, offset: CGPoint(x: -0.0382, y: -0.0139)),
        .music("dottedQuarter", "Dotted Quarter Note", .leland, "\u{E1D5}", scale: 0.9232, offset: CGPoint(x: 0.0357, y: -0.0139), dot: CGPoint(x: 0.0601, y: 0.0028)),
        .music("quarterDown", "Quarter Note (Stem Down)", .leland, "\u{E1D6}", scale: 0.9232, offset: CGPoint(x: 0.0312, y: 0.0139)),
        .music("dottedQuarterDown", "Dotted Quarter Note (Stem Down)", .leland, "\u{E1D6}", scale: 0.9232, offset: CGPoint(x: 0.106, y: 0.0139), dot: CGPoint(x: 0.0638, y: 0.0224)),
        .music("eighth", "Eighth Note", .leland, "\u{E1D7}", scale: 0.9232, offset: CGPoint(x: 0.0764, y: -0.0104)),
        .music("dottedEighth", "Dotted Eighth Note", .leland, "\u{E1D7}", scale: 0.9232, offset: CGPoint(x: 0.0764, y: -0.0104), dot: CGPoint(x: -0.1957, y: 0.0387)),
        .music("eighthDown", "Eighth Note (Stem Down)", .leland, "\u{E1D8}", scale: 0.9232, offset: CGPoint(x: 0.0243, y: 0.0)),
        .music("dottedEighthDown", "Dotted Eighth Note (Stem Down)", .leland, "\u{E1D8}", scale: 0.9232, offset: CGPoint(x: 0.1028, y: 0.0), dot: CGPoint(x: 0.0713, y: -0.0007)),
        .music("sixteenth", "Sixteenth Note", .leland, "\u{E1D9}", scale: 0.9232, offset: CGPoint(x: 0.0764, y: -0.0104)),
        .music("dottedSixteenth", "Dotted Sixteenth Note", .leland, "\u{E1D9}", scale: 0.9232, offset: CGPoint(x: 0.0764, y: -0.0104), dot: CGPoint(x: -0.187, y: 0.0388)),
        .music("sixteenthDown", "Sixteenth Note (Stem Down)", .leland, "\u{E1DA}", scale: 0.9232, offset: CGPoint(x: 0.0174, y: 0.0)),
        .music("dottedSixteenthDown", "Dotted Sixteenth Note (Stem Down)", .leland, "\u{E1DA}", scale: 0.9232, offset: CGPoint(x: 0.0894, y: 0.0), dot: CGPoint(x: 0.0562, y: 0.0219)),
        .music("halfRest", "Half Rest", .leland, "\u{E4E4}", scale: 0.945, offset: CGPoint(x: 0.0035, y: 0.0)),
        .music("quarterRest", "Quarter Rest", .leland, "\u{E4E5}", scale: 0.945, offset: CGPoint(x: 0.0, y: 0.0)),
        .music("eighthRest", "Eighth Rest", .leland, "\u{E4E6}", scale: 0.945, offset: CGPoint(x: 0.0, y: 0.0035)),
        .music("sixteenthRest", "Sixteenth Rest", .leland, "\u{E4E7}", scale: 0.945, offset: CGPoint(x: 0.0035, y: 0.0)),
        .music("dottedHalfRest", "Dotted Half Rest", .leland, "\u{E4E4}", scale: 0.945, offset: CGPoint(x: 0.1046, y: 0.0), dot: CGPoint(x: 0.1144, y: 0.0587)),
        .music("dottedQuarterRest", "Dotted Quarter Rest", .leland, "\u{E4E5}", scale: 0.945, offset: CGPoint(x: 0.0954, y: 0.0), dot: CGPoint(x: 0.1025, y: 0.1082)),
        .music("dottedEighthRest", "Dotted Eighth Rest", .leland, "\u{E4E6}", scale: 0.945, offset: CGPoint(x: 0.0652, y: 0.0035), dot: CGPoint(x: 0.0373, y: -0.0313)),
        .music("dottedSixteenthRest", "Dotted Sixteenth Rest", .leland, "\u{E4E7}", scale: 0.945, offset: CGPoint(x: 0.0507, y: 0.0), dot: CGPoint(x: -0.0004, y: -0.162)),
    ]
}

extension StampLibrary {
    private static func text(_ name: String, _ title: String, _ font: StampFont, _ text: String, scale: CGFloat) -> Stamp {
        .music(name, title, font, text, scale: scale, offset: .zero)
    }

    private static func timeSignature(_ top: Int, _ bottom: Int) -> Stamp {
        .music("time\(top)\(bottom)", "\(top)/\(bottom) Time", .timeSignature, "\(top)/\(bottom)", scale: 0.45, offset: .zero)
    }

    static let proStamps: [Stamp] = [
        .music("segno", "Segno", .bravura, "\u{E047}", scale: 0.8, offset: .zero),
        .music("coda", "Coda", .bravura, "\u{E048}", scale: 0.8, offset: .zero),
        text("dc", "D.C.", .serifBold, "D.C.", scale: 0.36),
        text("ds", "D.S.", .serifBold, "D.S.", scale: 0.36),
        text("codaText", "Coda Text", .serifBold, "coda", scale: 0.4),
        text("fine", "Fine", .serifItalic, "fine", scale: 0.5),
        text("cresc", "Crescendo", .serifItalic, "cresc.", scale: 0.34),
        text("dim", "Diminuendo", .serifItalic, "dim.", scale: 0.44),
        text("rit", "Ritardando", .serifItalic, "rit.", scale: 0.55),
        text("rall", "Rallentando", .serifItalic, "rall.", scale: 0.45),
        .music("gClef", "Treble Clef", .bravura, "\u{E050}", scale: 0.5, offset: .zero),
        .music("fClef", "Bass Clef", .bravura, "\u{E062}", scale: 0.9, offset: .zero),
        .music("cClef", "C Clef", .bravura, "\u{E05C}", scale: 0.8, offset: .zero),
        .music("commonTime", "Common Time", .bravura, "\u{E08A}", scale: 1.0, offset: .zero),
        .music("cutTime", "Cut Time", .bravura, "\u{E08B}", scale: 1.0, offset: .zero),
        timeSignature(4, 4), timeSignature(3, 4), timeSignature(2, 4), timeSignature(2, 2), timeSignature(3, 8),
        timeSignature(6, 8), timeSignature(9, 8), timeSignature(12, 8), timeSignature(5, 4), timeSignature(6, 4),
        .symbol("eyeglasses"),
        .music("bracketBottomLeft", "Bracket Bottom Left", .drawn, "bracketBottomLeft", scale: 1, offset: .zero),
        .music("bracketTopLeft", "Bracket Top Left", .drawn, "bracketTopLeft", scale: 1, offset: .zero),
        .music("bracketBottomRight", "Bracket Bottom Right", .drawn, "bracketBottomRight", scale: 1, offset: .zero),
        .music("bracketTopRight", "Bracket Top Right", .drawn, "bracketTopRight", scale: 1, offset: .zero),
    ] + (0...9).map { text("figure\($0)", "Figure \($0)", .sans, "\($0)", scale: 0.6) }
        + (0...9).map { .symbol("\($0).circle") }
        + (1...10).map { .symbol("\($0).circle.fill") }
        + romanNumerals.map { text("roman\($0)", "Roman \($0)", .serif, $0, scale: 0.5) }
        + romanNumerals.map { text("romanLower\($0)", "Roman \($0.lowercased())", .serif, $0.lowercased(), scale: 0.5) }

    private static let romanNumerals = ["I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X"]
}
