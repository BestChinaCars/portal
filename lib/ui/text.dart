import 'package:emoji_regex/emoji_regex.dart';
import 'package:fl_clash/ui/flag.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:fl_clash/ui/measure.dart';
import 'package:fl_clash/ui/text_style.dart';
import 'package:material_ui/material_ui.dart';

class TooltipText extends StatelessWidget {
  final Text text;

  const TooltipText({super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        final isOverflow = MeasureScope.of(
          context,
        ).computeTextIsOverflow(text, maxWidth: maxWidth);
        if (isOverflow) {
          return Tooltip(
            triggerMode: TooltipTriggerMode.longPress,
            preferBelow: false,
            message: text.data,
            child: text,
          );
        }
        return text;
      },
    );
  }
}

class TooltipLabel extends StatelessWidget {
  final String text;
  final TextStyle? style;
  final int maxLines;

  const TooltipLabel(this.text, {super.key, this.style, this.maxLines = 2});

  @override
  Widget build(BuildContext context) {
    return TooltipText(
      text: Text(
        text,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
        style: DefaultTextStyle.of(context).style.merge(style),
      ),
    );
  }
}

class EmojiText extends StatelessWidget {
  // Windows' system emoji font does not compose regional indicators into flags.
  // The app already bundles square SVG flags, so no font installation is needed.
  static final _flagEmoji = RegExp(
    '[\\u{1F1E6}-\\u{1F1FF}][\\u{1F1E6}-\\u{1F1FF}]',
    unicode: true,
  );
  static const _flagWidth = 1.2;
  static const _flagHeight = 0.9;

  static String _countryCode(String flag) => String.fromCharCodes([
    for (final rune in flag.runes) rune - 0x1F1E6 + 0x41,
  ]);

  final String text;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;

  const EmojiText(
    this.text, {
    super.key,
    this.maxLines,
    this.overflow,
    this.style,
  });

  /// The spans [EmojiText] lays [text] out in, emoji in their own font.
  /// On Windows, known country flags use bundled SVGs rather than OS glyphs.
  static TextSpan spanOf(
    String text,
    TextStyle? style, {
    TextScaler textScaler = TextScaler.noScaling,
  }) {
    final spans = <InlineSpan>[];
    final windows = defaultTargetPlatform == TargetPlatform.windows;
    final matches =
        <({int start, int end, bool flag})>[
          for (final match in emojiRegex().allMatches(text))
            (start: match.start, end: match.end, flag: false),
          if (windows)
            for (final match in _flagEmoji.allMatches(text))
              if (CountryFlag.has(_countryCode(match.group(0)!)))
                (start: match.start, end: match.end, flag: true),
        ]..sort((a, b) {
          final order = a.start.compareTo(b.start);
          return order != 0 ? order : (a.flag ? -1 : 1);
        });

    var lastMatchEnd = 0;
    for (final match in matches) {
      if (match.start < lastMatchEnd) continue;
      if (match.start > lastMatchEnd) {
        spans.add(
          TextSpan(
            text: text.substring(lastMatchEnd, match.start),
            style: style,
          ),
        );
      }
      if (match.flag) {
        final code = _countryCode(text.substring(match.start, match.end));
        final size = textScaler.scale(style?.fontSize ?? 14);
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Semantics(
              label: code,
              image: true,
              child: SizedBox(
                width: size * _flagWidth,
                height: size * _flagHeight,
                child: CountryFlag(countryCode: code),
              ),
            ),
          ),
        );
      } else {
        spans.add(
          TextSpan(
            text: text.substring(match.start, match.end),
            style: (style ?? const TextStyle()).copyWith(
              fontFamily: FontFamily.twEmoji.value,
            ),
          ),
        );
      }
      lastMatchEnd = match.end;
    }
    if (lastMatchEnd < text.length) {
      spans.add(TextSpan(text: text.substring(lastMatchEnd), style: style));
    }
    return TextSpan(children: spans);
  }

  /// The width [EmojiText] lays [text] out at on one line under [style].
  static double widthOf(BuildContext context, String text, TextStyle style) {
    final windows = defaultTargetPlatform == TargetPlatform.windows;
    final effectiveStyle = windows
        ? DefaultTextStyle.of(context).style.merge(style)
        : style;
    final textScaler = MediaQuery.textScalerOf(context);
    final content = spanOf(
      text,
      windows ? effectiveStyle : null,
      textScaler: textScaler,
    );
    final size = textScaler.scale(effectiveStyle.fontSize ?? 14);
    final painter = TextPainter(
      text: TextSpan(
        style: MediaQuery.boldTextOf(context)
            ? effectiveStyle.merge(const TextStyle(fontWeight: FontWeight.bold))
            : effectiveStyle,
        children: [content],
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      locale: Localizations.maybeLocaleOf(context),
      maxLines: 1,
    );
    painter.setPlaceholderDimensions([
      for (final _ in content.children!.whereType<WidgetSpan>())
        PlaceholderDimensions(
          size: Size(size * _flagWidth, size * _flagHeight),
          alignment: PlaceholderAlignment.middle,
        ),
    ]);
    try {
      painter.layout();
      return painter.maxIntrinsicWidth;
    } finally {
      painter.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      spanOf(
        text,
        defaultTargetPlatform == TargetPlatform.windows
            ? (style ?? DefaultTextStyle.of(context).style)
            : style,
        textScaler: MediaQuery.textScalerOf(context),
      ),
      style: style,
      maxLines: maxLines,
      overflow: overflow ?? TextOverflow.clip,
    );
  }
}
