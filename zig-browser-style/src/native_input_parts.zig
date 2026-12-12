//! Stock Chromium retained terminal pseudo identities and their necessary
//! connected HTML input owner sets. Legacy vendor selectors can survive
//! CSSOM even when CSS.supports(selector()) reports false.
//! A matching owner is a paint debt, never evidence the pseudo rasterizes.
const std = @import("std");
pub const Mask = u16;
pub const Owner = enum(u4) {
    search,
    date,
    time,
    month,
    week,
    datetime_local,
    number,
    range,
    color,
    file,
    pub fn bit(self: Owner) Mask {
        return @as(Mask, 1) << @backingInt(self);
    }
};
pub const all_bits: Mask = (@as(Mask, 1) << std.enums.values(Owner).len) - 1;
pub fn fromEffectiveType(raw: []const u8) Mask {
    if (std.ascii.eqlIgnoreCase(raw, "datetime-local")) return Owner.datetime_local.bit();
    inline for (std.enums.values(Owner)) |owner| {
        if (owner != .datetime_local and std.ascii.eqlIgnoreCase(raw, @tagName(owner))) return owner.bit();
    }
    return 0;
}
pub const temporal = Owner.date.bit() | Owner.time.bit() | Owner.month.bit() | Owner.week.bit() | Owner.datetime_local.bit();
/// Number is the witnessed active stock owner. Include temporal owners
/// conservatively; absent pixels in five authored states are not proof
/// that those widgets lack every spin surface on this rendering path.
pub const spin_owners = Owner.number.bit() | temporal;
const date_like = Owner.date.bit() | Owner.datetime_local.bit();
const clock_like = Owner.time.bit() | Owner.datetime_local.bit();
const descriptor = struct { []const u8, []const u8, Mask };
// Each parsed pseudo remains its own identity. Conservatively treat hidden
// old search parts as potential search debt, and old spin parts as
// numeric/temporal debt. Never infer supported renderer ink from a slot.
pub const table = [_]descriptor{
    .{ "ua_search_decoration", "-webkit-search-decoration", Owner.search.bit() },
    .{ "ua_search_cancel_button", "-webkit-search-cancel-button", Owner.search.bit() },
    .{ "ua_search_results_button", "-webkit-search-results-button", Owner.search.bit() },
    .{ "ua_search_results_decoration", "-webkit-search-results-decoration", Owner.search.bit() },
    .{ "ua_date_time_value", "-webkit-date-and-time-value", temporal },
    .{ "ua_datetime_edit", "-webkit-datetime-edit", temporal },
    .{ "ua_datetime_fields", "-webkit-datetime-edit-fields-wrapper", temporal },
    .{ "ua_datetime_text", "-webkit-datetime-edit-text", temporal },
    .{ "ua_datetime_day", "-webkit-datetime-edit-day-field", date_like },
    .{ "ua_datetime_hour", "-webkit-datetime-edit-hour-field", clock_like },
    .{ "ua_datetime_minute", "-webkit-datetime-edit-minute-field", clock_like },
    .{ "ua_datetime_month", "-webkit-datetime-edit-month-field", date_like | Owner.month.bit() },
    .{ "ua_datetime_year", "-webkit-datetime-edit-year-field", date_like | Owner.month.bit() | Owner.week.bit() },
    .{ "ua_datetime_week", "-webkit-datetime-edit-week-field", Owner.week.bit() },
    .{ "ua_datetime_second", "-webkit-datetime-edit-second-field", clock_like },
    .{ "ua_datetime_millisecond", "-webkit-datetime-edit-millisecond-field", clock_like },
    .{ "ua_datetime_meridiem", "-webkit-datetime-edit-meridiem-field", clock_like },
    .{ "ua_calendar_picker", "-webkit-calendar-picker-indicator", temporal },
    .{ "ua_inner_spin", "-webkit-inner-spin-button", spin_owners },
    .{ "ua_outer_spin", "-webkit-outer-spin-button", spin_owners },
    .{ "ua_slider_track", "-webkit-slider-runnable-track", Owner.range.bit() },
    .{ "ua_slider_thumb", "-webkit-slider-thumb", Owner.range.bit() },
    .{ "ua_color_swatch", "-webkit-color-swatch", Owner.color.bit() },
    .{ "ua_color_swatch_wrapper", "-webkit-color-swatch-wrapper", Owner.color.bit() },
    .{ "ua_file_upload_button", "-webkit-file-upload-button", Owner.file.bit() },
};
/// Closed stock reset cohort; no spin/week/day-time-text shortcuts, search
/// cancel, or other vendor part borrows this independently observed absence.
pub const TemporalReset = enum(u4) {
    ua_date_time_value,
    ua_datetime_edit,
    ua_datetime_fields,
    ua_datetime_year,
    ua_datetime_month,
    ua_datetime_day,
    ua_datetime_hour,
    ua_datetime_minute,
    ua_datetime_second,
    ua_datetime_millisecond,
    ua_datetime_meridiem,
    ua_calendar_picker,

    pub fn fromTarget(target: anytype) ?TemporalReset {
        return std.meta.stringToEnum(TemporalReset, @tagName(target));
    }

    pub fn selector(self: TemporalReset) []const u8 {
        return knownSelector(self);
    }
};

pub const SpinReset = enum(u1) {
    ua_inner_spin,
    ua_outer_spin,

    pub fn fromTarget(target: anytype) ?SpinReset {
        return std.meta.stringToEnum(SpinReset, @tagName(target));
    }

    pub fn selector(self: SpinReset) []const u8 {
        return knownSelector(self);
    }
};

fn knownSelector(target: anytype) []const u8 {
    inline for (table) |entry| {
        if (std.mem.eql(u8, @tagName(target), entry[0])) return "::" ++ entry[1];
    }
    unreachable; // Only closed typed reset cohorts call this helper.
}

pub const LinkedSelectorAuthority = struct {
    search_decoration: bool = false,
    temporal_reset: bool = false,
    spin_reset: bool = false,
    ordinary_button_type_where: bool = false,

    pub fn any(self: LinkedSelectorAuthority) bool {
        return self.search_decoration or self.temporal_reset or self.spin_reset or self.ordinary_button_type_where;
    }

    pub fn target(self: LinkedSelectorAuthority, comptime T: type, selector: []const u8) ?T {
        if (!std.mem.startsWith(u8, selector, "::")) return null;
        const found = parseTarget(T, selector[2..]) orelse return null;
        if (found == @field(T, "ua_search_decoration") and self.search_decoration) return found;
        if (self.temporal_reset and TemporalReset.fromTarget(found) != null) return found;
        if (self.spin_reset and SpinReset.fromTarget(found) != null) return found;
        return null;
    }
};

pub fn parseTarget(comptime T: type, token: []const u8) ?T {
    inline for (table) |entry| {
        if (std.ascii.eqlIgnoreCase(token, entry[1])) return @field(T, entry[0]);
    }
    return null;
}
pub fn required(target: anytype) Mask {
    const name = @tagName(target);
    if (std.mem.eql(u8, name, "file_selector_button")) return Owner.file.bit();
    inline for (table) |entry| {
        if (std.mem.eql(u8, name, entry[0])) return entry[2];
    }
    return 0;
}
test "effective type bits do not treat defaults, radio or whitespace-padded spellings as another control" {
    try std.testing.expectEqual(Owner.search.bit(), fromEffectiveType("SeArCh"));
    try std.testing.expectEqual(Owner.datetime_local.bit(), fromEffectiveType("DATETIME-LOCAL"));
    for ([_][]const u8{ "", " file ", "radio", "checkbox", "datetime_local", "search-results-button" }) |kind|
        try std.testing.expectEqual(@as(Mask, 0), fromEffectiveType(kind));
}
