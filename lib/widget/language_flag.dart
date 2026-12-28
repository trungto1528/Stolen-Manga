import 'package:country_icons/country_icons.dart';
import 'package:flutter/material.dart';

String? languageToCountryCode(String? language) {
  if (language == null || language.isEmpty) return null;
  switch (language.toLowerCase()) {
    case 'en':
      return 'us';
    case 'vi':
      return 'vn';
    case 'ja':
      return 'jp';
    case 'ko':
      return 'kr';
    case 'zh':
      return 'cn';
    case 'fr':
      return 'fr';
    case 'de':
      return 'de';
    case 'es':
      return 'es';
    case 'pt':
      return 'pt';
    case 'ru':
      return 'ru';
    case 'ar':
      return 'sa';
    case 'tr':
      return 'tr';
    case 'id':
      return 'id';
    case 'th':
      return 'th';
    default:
      return null;
  }
}

String languageLabel(String? language) {
  if (language == null || language.isEmpty) return 'Không rõ';
  switch (language.toLowerCase()) {
    case 'en':
      return 'Tiếng Anh';
    case 'vi':
      return 'Tiếng Việt';
    default:
      return language.toUpperCase();
  }
}

Widget languageFlagIcon(String? language,
    {double size = 16, Color? color, bool showUnknown = true}) {
  final countryCode = languageToCountryCode(language);
  if (countryCode != null) {
    return SizedBox(
      width: size,
      height: size,
      child: CountryIcons.getSvgFlag(countryCode),
    );
  }
  if (showUnknown) {
    return SizedBox(
      width: size,
      height: size,
      child: Icon(Icons.help_outline, size: size, color: color),
    );
  }
  return const SizedBox.shrink();
}

class LanguageFlag extends StatelessWidget {
  final String? language;
  final double size;
  final bool showLabel;
  final TextStyle? labelStyle;
  final Color? iconColor;

  const LanguageFlag({
    super.key,
    required this.language,
    this.size = 16,
    this.showLabel = false,
    this.labelStyle,
    this.iconColor,
  });

  @override
  Widget build(BuildContext context) {
    final countryCode = languageToCountryCode(language);
    final hasFlag = countryCode != null;

    final icon = countryCode != null
        ? SizedBox(
            width: size,
            height: size,
            child: CountryIcons.getSvgFlag(countryCode),
          )
        : SizedBox(
            width: size,
            height: size,
            child: Icon(Icons.help_outline, size: size, color: iconColor),
          );

    if (!showLabel) return icon;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        icon,
        const SizedBox(width: 6),
        Text(
          hasFlag ? languageLabel(language) : 'Không rõ',
          style: labelStyle ??
              TextStyle(
                fontSize: size * 0.75,
                color: iconColor,
              ),
        ),
      ],
    );
  }
}
