/// Adjoining vertical margins: the largest positive and the most negative one, which add up to
/// the collapsed margin (CSS 2.2, 8.3.1).
pub const MarginStrut = struct {
    positive: f32 = 0,
    negative: f32 = 0,

    pub fn of(margin: f32) MarginStrut {
        return .{ .positive = @max(0, margin), .negative = @min(0, margin) };
    }

    pub fn join(a: MarginStrut, b: MarginStrut) MarginStrut {
        return .{ .positive = @max(a.positive, b.positive), .negative = @min(a.negative, b.negative) };
    }

    pub fn sum(self: MarginStrut) f32 {
        return self.positive + self.negative;
    }
};
