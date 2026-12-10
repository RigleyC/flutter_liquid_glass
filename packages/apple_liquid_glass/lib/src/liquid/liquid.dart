import 'package:apple_liquid_glass/foundation.dart';
import 'package:apple_liquid_glass/src/liquid/lens_content.dart';
import 'package:apple_liquid_glass/src/liquid/lens_shadows.dart';
import 'package:apple_liquid_glass/src/liquid/scroll_edge.dart';
import 'package:apple_liquid_glass/src/liquid/underlay_layers.dart';
import 'package:apple_liquid_glass/surfaces.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:kinesis/widgets.dart';
import 'package:liquid_glass_renderer/painting.dart';
import 'package:liquid_glass_renderer/widgets.dart';

part 'package:apple_liquid_glass/src/liquid/liquid_group.dart';

/// The liquid renderer: every surface is liquid glass, and the members of
/// a group share one glass layer.
///
/// A lone body whose [GlassFrame.outline] has a field is shaded from that
/// field in a layer of its own, which casts its shadow by the field's edge;
/// an outlined body in a group or without a field draws flat.
/// The renderer chooses from the frame the surface builds with, not per
/// frame.
///
/// A surface outside a group draws as a group of one, and a track as a
/// plain fill, as iOS draws one. A lens or knob is an opaque platter at
/// rest and gets a glass layer of its own over the platter only while it
/// is lifted.
///
/// Layers use the fitted iOS 27 settings: clear for clear glass (a group
/// only when all its members are clear), regular in the ambient brightness
/// ([GlassTraits.brightness]) otherwise, both at the Liquid Glass slider's
/// position ([GlassTraits.glassTintAmount]).
///
/// Under Reduce Transparency the surfaces draw flat, an unmeasured
/// stand-in for iOS's frosted glass.
///
/// A body whose control is focused from the keyboard draws Flutter's
/// Cupertino focus ring outside its shape, and a hovered one a pressed
/// body's wash at half strength over it ([GlassSurfaceDetails.states]),
/// both plain painting over the glass that costs it no pass.
///
/// Until full glass has loaded, and where it does not, the layers draw fake
/// glass, as [FakeGlassRenderer] does.
base class LiquidGlassRenderer extends GlassRenderer {
  /// Creates the liquid renderer.
  const LiquidGlassRenderer();

  /// Whether every layer draws fake glass.
  @internal
  bool get fake => false;

  @override
  Widget buildSurface(BuildContext context, GlassSurfaceDetails details) =>
      buildHighlights(context, details, _body(context, details));

  Widget _body(BuildContext context, GlassSurfaceDetails details) {
    if (GlassTraits.of(context).reduceTransparency ||
        details.role == GlassRole.track) {
      return FlatGlassRenderer.flatSurface(context, details);
    }
    if (details.role == GlassRole.lens) {
      return _LiquidLens(details: details, fake: fake);
    }
    final grouped = _LiquidGroupScope.maybeOf(context) != null;
    if (details.frame.value.outline case final outline?
        when grouped || !outline.hasField) {
      return FlatGlassRenderer.flatSurface(context, details);
    }
    if (grouped) return _LiquidSurface(details: details);
    return _LiquidGroup(
      fake: fake,
      glass: details.glass,
      body: details.frame,
      child: _LiquidSurface(details: details),
    );
  }

  @override
  Widget buildScrollEdge(
    BuildContext context,
    GlassScrollEdgeDetails details,
  ) => GlassTraits.of(context).reduceTransparency
      ? super.buildScrollEdge(context, details)
      : ScrollEdge(details: details);

  @override
  Widget buildGroup(BuildContext context, GlassGroupDetails details) {
    if (GlassTraits.of(context).reduceTransparency) return details.child;
    return _LiquidGroup(
      fake: fake,
      blend: details.merge.spacing,
      child: details.child,
    );
  }

  @override
  bool operator ==(Object other) => other.runtimeType == runtimeType;

  @override
  int get hashCode => runtimeType.hashCode;

  /// The glass of a body made of [glass].
  ///
  /// The brightness, the Liquid Glass slider and Reduce Transparency come
  /// from the `LiquidGlassTheme` above the layer ([GlassTraits]).
  @internal
  static LiquidGlassSettings materialOf(Glass glass) => glass.isClear
      ? const LiquidGlassSettings.ios27Clear()
      : const LiquidGlassSettings.ios27Regular();
}

/// The liquid renderer on fake glass: every surface blurred and lit, with
/// no refraction. Cheaper than real glass, and the glass a platform without
/// shader filters, such as the web, can draw.
final class FakeGlassRenderer extends LiquidGlassRenderer {
  /// Creates the fake glass renderer.
  const FakeGlassRenderer();

  @override
  bool get fake => true;
}

// The tint [frame] gives a body whose glass has [own], crossing from it
// (or from none: an untinted iOS material is one with a transparent tint)
// by the frame's amount, or null where the frame keeps the glass's look.
Color? _tintOf(GlassFrame frame, Color? own) {
  final tint = frame.tint;
  final amount = frame.tintAmount.clamp(0.0, 1.0);
  if (tint == null || amount == 0) return null;
  if (amount == 1) return tint;
  return Color.lerp(own ?? tint.withValues(alpha: 0), tint, amount);
}

/// The glass of [lens], [lift] of the way from its resting platter to glass.
///
/// The renderer draws a lifted lens as iOS 27 does, worn at the lens's short
/// side, by the law these controls measured from UIKit on iOS 27.2: a small
/// lens (a knob or a thumb) rests bending what lies under it by 50 and
/// blurred by 6 and lifts clear, a large one rests clear and parts colours at
/// its rim, and a lens that pulls reads its surroundings in by
/// [GlassLens.pull] at [GlassLens.pullHeight].
///
/// The glass shades nothing itself: the shadow regular glass carries inside
/// its rim is off, and the lens's own shadows are drawn over it
/// ([LensShadowLaw]). What a large lens selects lies over this glass, bent by
/// a law of its own and parted as the glass is ([LensContentLaw]).
LiquidGlassSettings _lensSettings(GlassLens lens, double lift) {
  final l = lift.clamp(0.0, 1.0);
  if (!lens.small) return LiquidGlassSettings.ios27Lens(lift: l);
  return lens.pull > 0
      ? LiquidGlassSettings.ios27Knob(lift: l)
      : LiquidGlassSettings.ios27Thumb(lift: l);
}

class _LiquidSurface extends StatefulWidget {
  const _LiquidSurface({required this.details});

  final GlassSurfaceDetails details;

  @override
  State<_LiquidSurface> createState() => _LiquidSurfaceState();
}

class _LiquidSurfaceState extends State<_LiquidSurface> {
  late final _shape = ValueNotifier(_shapeFrame);
  late Brightness _brightness;
  _LiquidGroupState? _group;

  ValueListenable<GlassFrame> get _source => widget.details.frame;

  LiquidGlassShapeFrame get _shapeFrame {
    final frame = _source.value;
    final opacity = frame.opacity.clamp(0.0, 1.0);
    return LiquidGlassShapeFrame(
      shape: frame.shape,
      tint: _tintOf(frame, widget.details.glass.tint),
      // A lens materializes as the lift brings it out of its resting
      // platter; every other body draws as far as its frame shows.
      visibility: widget.details.role == GlassRole.lens
          ? GlassFrame.glassnessAt(frame.lift) * opacity
          : opacity,
      rect: frame.bodyRect,
      scaleX: frame.scaleX,
      scaleY: frame.scaleY,
      glow: switch (frame.glow) {
        final glow? => LiquidGlassGlow(
          center: glow.center,
          sigma: glow.radius,
          gain: glow.gainOn(widget.details.glass, _brightness),
          wash: glow.wash,
        ),
        null => null,
      },
    );
  }

  @override
  void initState() {
    super.initState();
    _source.addListener(_onFrame);
  }

  @override
  void didUpdateWidget(_LiquidSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.details.frame != _source) {
      oldWidget.details.frame.removeListener(_onFrame);
      _source.addListener(_onFrame);
    }
  }

  @override
  void dispose() {
    _source.removeListener(_onFrame);
    _group?.reportGlass(this, null);
    _shape.dispose();
    super.dispose();
  }

  void _onFrame() => _shape.value = _shapeFrame;

  @override
  Widget build(BuildContext context) {
    final group = _LiquidGroupScope.maybeOf(context)!;
    if (!identical(group, _group)) {
      _group?.reportGlass(this, null);
      _group = group;
    }
    group.reportGlass(this, widget.details.glass);
    _brightness = GlassTraits.of(context).brightness;
    _shape.value = _shapeFrame;
    return LiquidGlass.live(
      frame: _shape,
      child: _LiquidGroupScope.outside(child: widget.details.child),
    );
  }
}
