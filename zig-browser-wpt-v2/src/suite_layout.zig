//! Authored layout geometry cases (BFC/IFC, margin collapse, flex, grid, tables, floats, sticky, aspect-ratio).

const runner = @import("runner.zig");
const suite_layout_flow = @import("suite_layout_flow.zig");
const suite_layout_flex_grid = @import("suite_layout_flex_grid.zig");
const suite_layout_geometry = @import("suite_layout_geometry.zig");

const TestCase = runner.TestCase;

pub const cases = [_]TestCase{
    .{
        .subsystem = .layout,
        .id = "layout/box-sizing-and-clamping",
        .name = "content-box vs border-box sizing",
        .related_upstream = .{ .repo = .wpt, .path = "css/css-ui/box-sizing-001.html", .blob = "870f4863774e904acbc581c9c375388fb357f16b" },
        .style = .wpt,
        .run_fn = suite_layout_flow.testBlockBoxSizingAndClamping,
    },
    .{
        .subsystem = .layout,
        .id = "layout/margin-collapse",
        .name = "Vertical margin collapse (positive and mixed-sign)",
        .style = .wpt,
        .run_fn = suite_layout_flow.testMarginCollapse,
    },
    .{
        .subsystem = .layout,
        .id = "layout/flex-grow-wrap-align",
        .name = "Flexbox flex-grow, flex-wrap, gap, and align-items",
        .style = .wpt,
        .run_fn = suite_layout_flex_grid.testFlexGrowShrinkWrapAndAlignment,
    },
    .{
        .subsystem = .layout,
        .id = "layout/grid-tracks-autoplace",
        .name = "CSS Grid fixed/fr tracks, gaps, and multi-row auto-placement",
        .style = .wpt,
        .run_fn = suite_layout_flex_grid.testGridTracksAndAutoPlacement,
    },
    .{
        .subsystem = .layout,
        .id = "layout/position-zindex-hittest",
        .name = "position: relative/absolute/fixed and z-index stacking hit-test",
        .style = .wpt,
        .run_fn = suite_layout_geometry.testPositioningAndZIndexHitTest,
    },
    .{
        .subsystem = .layout,
        .id = "layout/overflow-scroll-clip",
        .name = "overflow: scroll clamping and display-list clip commands",
        .style = .wpt,
        .run_fn = suite_layout_geometry.testOverflowScrollAndDisplayListClip,
    },
    .{
        .subsystem = .layout,
        .id = "layout/min-max-clamping-and-justify",
        .name = "min-height/max-width clamping and flex justify-content: space-between",
        .style = .wpt,
        .run_fn = suite_layout_flex_grid.testMinMaxClampingAndJustifySpaceBetween,
    },
    .{
        .subsystem = .layout,
        .id = "layout/flex-column-order-and-shrink",
        .name = "Flexbox column direction, order sorting, and proportional flex-shrink",
        .related_upstream = .{ .repo = .wpt, .path = "css/css-flexbox/flex-shrink-001.html", .blob = "b4e4851690b8e155496531e66943f9b0e6a37b24" },
        .style = .wpt,
        .run_fn = suite_layout_flex_grid.testFlexColumnOrderAndShrink,
    },
    .{
        .subsystem = .layout,
        .id = "layout/grid-repeat-and-span",
        .name = "CSS Grid repeat(3, 1fr) track expansion and grid-column span",
        .style = .wpt,
        .run_fn = suite_layout_flex_grid.testGridRepeatAndColumnSpan,
    },
    .{
        .subsystem = .layout,
        .id = "layout/display-none-and-pointer-events",
        .name = "display: none zero-box exclusion and pointer-events: none hit-test pass-through",
        .style = .wpt,
        .run_fn = suite_layout_geometry.testDisplayNoneAndPointerEventsBypass,
    },
    .{
        .subsystem = .layout,
        .id = "layout/css-table-sections-colspan-rowspan",
        .name = "CSS table layout with thead/tbody/tfoot reordering, colspan, and rowspan",
        .style = .wpt,
        .run_fn = suite_layout_flow.testCssTableSectionsColspanRowspan,
    },
    .{
        .subsystem = .layout,
        .id = "layout/css-floats-and-bfc-clearance",
        .name = "CSS float: left/right placement and clear: both BFC clearance",
        .style = .wpt,
        .run_fn = suite_layout_flow.testCssFloatsAndBfcClearance,
    },
    .{
        .subsystem = .layout,
        .id = "layout/ifc-inline-wrap-and-inline-block",
        .name = "Inline Formatting Context line wrapping with inline-block boxes",
        .related_upstream = .{ .repo = .wpt, .path = "css/CSS2/normal-flow/inline-block-001.xht", .blob = "648ec944360e68583e6d75e51efe47ac991e796a" },
        .style = .wpt,
        .run_fn = suite_layout_flow.testIfcInlineWrapAndInlineBlock,
    },
    .{
        .subsystem = .layout,
        .id = "layout/position-sticky-scroll-clamp",
        .name = "position: sticky viewport scroll clamping inside scroll container",
        .related_upstream = .{ .repo = .wpt, .path = "css/css-position/sticky/position-sticky-top.html", .blob = "9929fc734bab4c9816200bdb04e859eedd11b110" },
        .style = .wpt,
        .run_fn = suite_layout_geometry.testPositionStickyScrollClamp,
    },
    .{
        .subsystem = .layout,
        .id = "layout/aspect-ratio-and-flex-basis-pct",
        .name = "CSS aspect-ratio intrinsic sizing and percentage flex-basis resolution",
        .related_upstream = .{ .repo = .wpt, .path = "css/css-sizing/aspect-ratio/block-aspect-ratio-001.html", .blob = "456e0b348a270077afeed1d82b3b27b33f88f775" },
        .style = .wpt,
        .run_fn = suite_layout_flex_grid.testAspectRatioAndFlexBasisPercent,
    },
    .{
        .subsystem = .layout,
        .id = "layout/container-queries-size-and-named",
        .name = "CSS @container inline-size/size queries, named ancestors, ranges, and cycle-safe patching",
        .style = .wpt,
        .run_fn = suite_layout_geometry.testContainerQueriesSizeAndNamed,
    },
    .{
        .subsystem = .layout,
        .id = "layout/grid-auto-fit-auto-fill-minmax",
        .name = "CSS Grid repeat(auto-fill|auto-fit, minmax()), intrinsic tracks, baseline, and justify-self",
        .style = .wpt,
        .run_fn = suite_layout_flex_grid.testGridAutoFitAutoFillMinmax,
    },
    .{
        .subsystem = .layout,
        .id = "layout/geometry-bounding-client-rects-and-offsets",
        .name = "CSSOM View getBoundingClientRect, multi-line getClientRects, offsetParent, and scroll metrics",
        .style = .wpt,
        .run_fn = suite_layout_geometry.testGeometryBoundingClientRectsAndOffsets,
    },
    .{
        .subsystem = .layout,
        .id = "layout/intersection-observer-thresholds-and-margin",
        .name = "IntersectionObserver rootMargin expansion, scroll clipping, and threshold crossing transitions",
        .style = .wpt,
        .run_fn = suite_layout_geometry.testIntersectionObserverThresholdsAndMargin,
    },
};
