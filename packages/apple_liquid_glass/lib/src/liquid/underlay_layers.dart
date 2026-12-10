import 'package:kinesis/widgets.dart';
import 'package:liquid_glass_renderer/composer.dart';
import 'package:meta/meta.dart';

bool _taught = false;

/// Teaches the composer how kinesis layers draw: pages and controls move on
/// them, and what lies under a copy's glass or scroll edge is drawn again only
/// from layers the composer knows.
@internal
void teachLiquidUnderlay() {
  if (_taught) return;
  _taught = true;
  LiquidGlassUnderlay.registerLayer<MotionTransitionLayer>(
    (layer) => LiquidGlassUnderlayEffects(
      transform: layer.total,
      clip: layer.clip,
      alpha: layer.alpha,
      blurSigma: layer.blur,
    ),
  );
}
