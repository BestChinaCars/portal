/// Display labels for a route's two-letter country code.
///
/// The code itself comes from a flag emoji on the terminal selected node,
/// never a historical connection or a guess. A known code gets its real
/// name in the app's language (Russian or English); an unknown code shows
/// the honest code; a null code is a neutral route and returns an empty
/// label, so the card draws only its neutral dot.
library;

import 'package:fl_clash/common/outbound.dart';
import 'package:fl_clash/common/string.dart' show StringExtension;
import 'package:fl_clash/models/models.dart';

/// Resolve the core's current selector chain to its terminal outbound.
/// Historical connection chains can belong to a previous selection; only
/// the terminal node describes the route selected now.
String? _selectedRouteTerminal(String groupName, List<Group> groups) {
  final byName = {for (final group in groups) group.name: group};
  if (!byName.containsKey(groupName)) return null;
  final seen = <String>{};
  String? name = groupName;
  while (name != null && seen.add(name)) {
    final group = byName[name];
    if (group == null) return name;
    name = group.now;
  }
  return null; // Missing selection or a group cycle is not an exit.
}

/// A DIRECT terminal is a route label, never a country flag.
bool selectedRouteIsDirect(String groupName, List<Group> groups) {
  final name = _selectedRouteTerminal(groupName, groups);
  return name != null &&
      isBuiltinOutboundName(name) &&
      name.trimLeft().toUpperCase().startsWith('DIRECT');
}

String? selectedRouteCountryCode(String groupName, List<Group> groups) {
  final name = _selectedRouteTerminal(groupName, groups);
  if (name == null || isBuiltinOutboundName(name)) return null;
  return name.flagCountryCode;
}

const routeCountryNamesEn = <String, String>{
  'AE': 'United Arab Emirates', 'AR': 'Argentina', 'AT': 'Austria',
  'AU': 'Australia', 'BE': 'Belgium', 'BR': 'Brazil', 'CA': 'Canada',
  'CH': 'Switzerland', 'CL': 'Chile', 'CN': 'China', 'CO': 'Colombia',
  'CZ': 'Czechia', 'DE': 'Germany', 'DK': 'Denmark', 'EG': 'Egypt',
  'ES': 'Spain', 'FI': 'Finland', 'FR': 'France', 'GB': 'United Kingdom',
  'HK': 'Hong Kong', 'ID': 'Indonesia', 'IE': 'Ireland', 'IL': 'Israel',
  'IN': 'India', 'IT': 'Italy', 'JP': 'Japan', 'KE': 'Kenya',
  'KR': 'South Korea', 'KZ': 'Kazakhstan', 'LU': 'Luxembourg',
  'MX': 'Mexico', 'MY': 'Malaysia', 'NG': 'Nigeria', 'NL': 'Netherlands',
  'NO': 'Norway', 'NZ': 'New Zealand', 'PE': 'Peru', 'PH': 'Philippines',
  'PL': 'Poland', 'PT': 'Portugal', 'RU': 'Russia', 'SA': 'Saudi Arabia',
  'SE': 'Sweden', 'SG': 'Singapore', 'TH': 'Thailand', 'TR': 'Turkey',
  'TW': 'Taiwan', 'UA': 'Ukraine', 'US': 'United States', 'VN': 'Vietnam',
  'ZA': 'South Africa',
};

const routeCountryNamesRu = <String, String>{
  'AE': 'ОАЭ', 'AR': 'Аргентина', 'AT': 'Австрия', 'AU': 'Австралия',
  'BE': 'Бельгия', 'BR': 'Бразилия', 'CA': 'Канада', 'CH': 'Швейцария',
  'CL': 'Чили', 'CN': 'Китай', 'CO': 'Колумбия', 'CZ': 'Чехия',
  'DE': 'Германия', 'DK': 'Дания', 'EG': 'Египет', 'ES': 'Испания',
  'FI': 'Финляндия', 'FR': 'Франция', 'GB': 'Великобритания',
  'HK': 'Гонконг', 'ID': 'Индонезия', 'IE': 'Ирландия', 'IL': 'Израиль',
  'IN': 'Индия', 'IT': 'Италия', 'JP': 'Япония', 'KE': 'Кения',
  'KR': 'Южная Корея', 'KZ': 'Казахстан', 'LU': 'Люксембург',
  'MX': 'Мексика', 'MY': 'Малайзия', 'NG': 'Нигерия',
  'NL': 'Нидерланды', 'NO': 'Норвегия', 'NZ': 'Новая Зеландия',
  'PE': 'Перу', 'PH': 'Филиппины', 'PL': 'Польша', 'PT': 'Португалия',
  'RU': 'Россия', 'SA': 'Саудовская Аравия', 'SE': 'Швеция',
  'SG': 'Сингапур', 'TH': 'Таиланд', 'TR': 'Турция', 'TW': 'Тайвань',
  'UA': 'Украина', 'US': 'США', 'VN': 'Вьетнам', 'ZA': 'ЮАР',
};

/// The route country's display name for a two-letter code: the real name
/// when the map knows it, the honest code when it does not, and an empty
/// string for a neutral (unknown) route. Never invents a country.
String routeCountryLabel(String? countryCode, {required bool russian}) {
  final code = countryCode?.trim().toUpperCase();
  if (code == null || code.length < 2) return '';
  final name = (russian ? routeCountryNamesRu : routeCountryNamesEn)[code];
  return name ?? code;
}
