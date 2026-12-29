/// What one render may still do, in the units of `Limits.max_raster_work`.
pub const Work = struct {
    left: u64,

    pub fn charge(self: *Work, amount: u64) error{RenderWorkLimitExceeded}!void {
        if (amount > self.left) return error.RenderWorkLimitExceeded;
        self.left -= amount;
    }
};
