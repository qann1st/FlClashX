import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import 'style.dart';

const _logoSize = 56.0;
const _connectHeight = 56.0;

/// The service's logo and name over a `providermode` dashboard.
class ProviderHeader extends ConsumerWidget {
  const ProviderHeader({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final headers = ref.watch(currentProfileProvider)?.headers;
    if (headers == null || headers.noService) {
      return const SizedBox.shrink();
    }
    final logoUrl = headers.noLogo ? null : headers.serviceLogo;
    final logoPath = logoUrl == null
        ? null
        : ref.watch(panelLogoPathProvider(logoUrl)).value;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      spacing: 12,
      children: [
        if (logoPath != null) _ServiceLogo(url: logoUrl!, path: logoPath),
        Flexible(
          child: EmojiText(
            headers.serviceName ?? appName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style:
                (logoPath == null ? AppTextStyle.title1 : AppTextStyle.title2)
                    .of(context, emphasized: true),
          ),
        ),
      ],
    );
  }
}

class _ServiceLogo extends StatelessWidget {
  const _ServiceLogo({required this.url, required this.path});

  final String url;
  final String path;

  @override
  Widget build(BuildContext context) {
    final isSvg =
        Uri.parse(url).path.toLowerCase().endsWith('.svg') ||
        path.toLowerCase().endsWith('.svg');
    final logo = isSvg
        ? SvgPicture.file(
            File(path),
            width: _logoSize,
            height: _logoSize,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          )
        : Image.file(
            File(path),
            width: _logoSize,
            height: _logoSize,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          );
    return ClipRSuperellipse(
      borderRadius: AppRadius.md,
      child: SizedBox.square(dimension: _logoSize, child: logo),
    );
  }
}

/// The start button at the foot of a `providermode` dashboard: filled with a
/// play glyph while stopped, easing into an outline in the primary color with
/// a stop glyph and the run time while running.
class ProviderConnectButton extends ConsumerWidget {
  const ProviderConnectButton({super.key});

  static const _duration = Duration(milliseconds: 300);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final colorScheme = context.colorScheme;
    final isStart = ref.watch(isStartProvider);
    final suspended = isStart && ref.watch(suspendProvider);
    final runTime = ref.watch(runTimeProvider);
    final label = suspended
        ? appLocalizations.suspended
        : isStart
        ? appLocalizations.stop
        : appLocalizations.start;
    final duration = context.motionDuration(_duration);
    void toggle() => ref.read(commonActionProvider.notifier).toggleRunning();
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        label: label,
        child: RisingHold(
          enabled: system.isAndroid,
          onHeld: toggle,
          child: SizedBox(
            width: double.infinity,
            height: _connectHeight,
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: isStart ? 1 : 0),
              duration: duration,
              curve: Curves.easeInOut,
              builder: (context, progress, _) {
                final ink = Color.lerp(
                  colorScheme.onPrimary,
                  colorScheme.primary,
                  progress,
                )!;
                final content = suspended
                    ? const GlyphIcon(AppGlyphs.wifiOff, size: 26, fill: 1)
                    : isStart
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 10,
                        children: [
                          const GlyphIcon(AppGlyphs.stop, size: 22, fill: 1),
                          Text(
                            getTimeText(runTime),
                            style: DashboardText.figure(
                              context,
                              AppTextStyle.headline,
                              color: ink,
                            ),
                          ),
                        ],
                      )
                    : GlyphIcon(AppGlyphs.playPause(0), size: 28, fill: 1);
                return FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: colorScheme.primary.withValues(
                      alpha: 1 - progress,
                    ),
                    foregroundColor: ink,
                    side: BorderSide(
                      color: colorScheme.primary.withValues(alpha: progress),
                      width: 1.5,
                    ),
                  ),
                  onPressed: toggle,
                  child: AnimatedSwitcher(
                    duration: duration,
                    switchInCurve: Curves.easeInOut,
                    switchOutCurve: Curves.easeInOut,
                    child: KeyedSubtree(
                      key: ValueKey((isStart, suspended)),
                      child: content,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
