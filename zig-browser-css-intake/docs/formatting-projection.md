# Grid and Flex projection boundaries

`grid_projection.zig` maps computed Grid tracks, template areas, line names, and item alignment to typed layout inputs. `flex_projection.zig` does the same for Flex axes, wrapping, margins, sizing, and alignment. Changes to Grid projection do not need to touch the Flex projection file or the intake collector, and vice versa.

These modules do not receive a DOM, output frame, archive flag, or paint authority. Intake still decides whether a source is eligible, which element owns the formatting context, and whether it can publish a frame. Layout still measures and positions the admitted boxes. Keep tests around typed mapping in the respective module, and add unchanged-origin replay coverage for changes to actual behavior.

This move preserves existing call sites and DOM source identities: an alias replaces each moving function at the boundary and no mapper algorithm is changed. Both modules' tests are registered in the normal intake test root.
