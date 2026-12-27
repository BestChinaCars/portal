part of 'portal_stage.dart';

// ISO/route code -> (label, silhouette recipe). Each part: motif, centre, width, height.
// Labels are catalog metadata, never displayed over the user's counters.
const portalAtlas = <String, List<(String, String)>>{
  'AE': [
    ('Дубай · Бурдж-Халифа', 'needle 50 40 99'),
    ('Дубай · Бурдж-эль-Араб', 'sail 49 67 86'),
  ],
  'AL': [
    ('Тирана · Пирамида', 'tirana 50 99 52'),
    ('Круя · крепость', 'fort 50 89 47 keep 30 24 68 roof 67 30 55'),
  ],
  'AM': [('Ереван · Каскад', 'steps 50 89 73'), ('Гарни', 'temple 50 68 56')],
  'AR': [
    ('Буэнос-Айрес · Обелиск', 'obelisk 50 17 95'),
    ('Буэнос-Айрес · Пуэнте-де-ла-Мухер', 'cable 50 116 64'),
  ],
  'AT': [
    ('Вена · собор Святого Стефана', 'gabled 43 68 48 spire 69 20 97'),
    ('Вена · Ризенрад', 'wheel 50 80 79'),
  ],
  'AU': [
    ('Сидней · Оперный театр', 'shell 50 98 50'),
    ('Сидней · Харбор-Бридж', 'bow 50 114 63 keep 10 10 47 keep 90 10 47'),
  ],
  'AZ': [
    ('Баку · Пламенные башни', 'sail 23 32 61 sail 48 36 83 sail 73 32 53'),
    ('Баку · Девичья башня', 'keep 45 45 76 taper 72 22 60'),
  ],
  'BA': [
    ('Мостар · Старый мост', 'hump 50 94 48 keep 9 14 65 roof 90 18 58'),
    ('Сараево · Себиль', 'kiosk 50 58 76'),
  ],
  'BD': [
    ('Дакка · Национальный мемориал', 'pyramid 50 82 90'),
    ('Дакка · розовый дворец', 'palace 50 106 39 dome 50 28 59'),
  ],
  'BE': [
    ('Брюссель · Атомиум', 'atom 50 83 92'),
    ('Брюссель · ратуша', 'palace 50 96 40 spire 46 19 97'),
  ],
  'BG': [
    (
      'София · собор Александра Невского',
      'dome 26 36 42 dome 74 36 42 dome 50 44 66 bell 31 16 81',
    ),
    ('Шипка · памятник Свободы', 'taper 50 52 68 crown 50 37 75'),
  ],
  'BH': [
    ('Манама · Всемирный торговый центр', 'twins 50 91 89'),
    (
      'Манама · мечеть Аль-Фатих',
      'dome 50 62 62 minaret 12 7 82 minaret 88 7 82',
    ),
  ],
  'BR': [
    ('Рио · Христос-Искупитель', 'christ 50 86 87'),
    ('Бразилиа · кафедральный собор', 'lotus 50 98 64'),
  ],
  'BY': [
    ('Минск · Национальная библиотека', 'crystal 50 74 66'),
    (
      'Мирский замок',
      'fort 50 90 38 roof 23 22 73 roof 78 22 73 roof 51 24 61',
    ),
  ],
  'CA': [
    ('Торонто · Си-Эн Тауэр', 'radio 49 35 99'),
    ('Оттава · Башня мира', 'palace 50 96 30 clock 50 24 95'),
  ],
  'CH': [
    ('Маттерхорн', 'peak 50 108 81'),
    ('Люцерн · Капельбрюкке', 'hall 50 110 21 roof 37 26 69'),
  ],
  'CL': [
    ('Сантьяго · Гран-Торре', 'peak 61 103 38 glass 41 28 90'),
    ('Рапануи · моаи', 'moai 30 31 67 moai 66 40 87'),
  ],
  'CN': [
    ('Пекин · Храм Неба', 'pagoda 50 78 79'),
    ('Шанхай · Восточная жемчужина', 'pearl 50 45 97'),
  ],
  'CO': [
    ('Картахена · Часовая башня', 'fort 50 97 24 clock 50 25 67'),
    ('Богота · Монсеррате', 'peak 50 117 52 gabled 47 26 63 bell 53 8 73'),
  ],
  'CR': [
    ('Ареналь', 'fuji 50 112 69'),
    ('Сан-Хосе · Национальный театр', 'temple 50 82 49 dome 50 24 61'),
  ],
  'CY': [
    ('Пафос · крепость', 'fort 50 78 45 keep 53 38 56'),
    ('Ларнака · акведук Камарес', 'aqueduct 50 121 44'),
  ],
  'CZ': [
    ('Прага · Тынский храм', 'gabled 50 49 49 spire 27 19 85 spire 73 19 85'),
    ('Прага · Карлов мост', 'aqueduct 50 119 23 roof 32 28 73'),
  ],
  'DE': [
    ('Берлин · Бранденбургские ворота', 'gate 50 97 55'),
    ('Берлин · телебашня', 'radio 50 27 100'),
  ],
  'DK': [
    (
      'Копенгаген · Розенборг',
      'palace 50 71 42 spire 21 14 65 spire 79 14 65 spire 50 20 88',
    ),
    ('Копенгаген · Круглая башня', 'keep 50 44 74 dome 50 16 84'),
  ],
  'DO': [
    ('Санто-Доминго · маяк Колумба', 'steps 50 106 43'),
    ('Санто-Доминго · Алькасар', 'aqueduct 50 88 47'),
  ],
  'DZ': [
    ('Алжир · памятник Славы', 'lattice 50 67 91'),
    ('Алжир · Нотр-Дам-д’Африк', 'dome 47 52 74 bell 81 15 63'),
  ],
  'EC': [
    ('Митад-дель-Мундо', 'orb 50 57 74'),
    (
      'Кито · Базилика дель-Вото-Насиональ',
      'gabled 50 53 56 spire 28 19 92 spire 72 19 92',
    ),
  ],
  'EE': [
    ('Таллин · Длинный Герман', 'fort 53 89 34 keep 37 25 81 mast 37 3 96'),
    ('Таллин · церковь Олевисте', 'gabled 53 55 38 spire 34 21 98'),
  ],
  'EG': [
    ('Гиза · пирамиды', 'pyramid 26 55 42 pyramid 76 48 38 pyramid 54 88 63'),
    ('Каирская телебашня', 'lattice 50 30 88'),
  ],
  'ES': [
    (
      'Барселона · Саграда Фамилия',
      'spire 16 14 66 spire 32 15 80 spire 50 18 98 spire 68 15 80 spire 84 14 66',
    ),
    ('Мадрид · Ворота Алькала', 'aqueduct 50 94 46 crown 50 31 57'),
  ],
  'EU': [
    ('Брюссель · Атомиум', 'atom 50 79 88'),
    ('Страсбург · Европарламент', 'oval 50 98 57'),
  ],
  'FI': [
    (
      'Хельсинки · кафедральный собор',
      'temple 50 80 38 dome 50 40 75 dome 22 13 51 dome 78 13 51',
    ),
    ('Хельсинки · Олимпийский стадион', 'oval 51 84 23 glass 76 12 86'),
  ],
  'FR': [
    ('Париж · Эйфелева башня', 'original'),
    ('Париж · Триумфальная арка', 'original'),
  ],
  'GB': [
    ('Лондон · Биг-Бен', 'palace 28 67 29 clock 63 26 95'),
    ('Лондон · Тауэрский мост', 'lift 50 126 78'),
  ],
  'GE': [
    ('Тбилиси · Нарикала', 'fort 50 96 32 keep 26 19 50 turret 58 22 68'),
    (
      'Гергети · Троицкая церковь',
      'peak 50 110 44 gabled 52 42 53 turret 53 19 79',
    ),
  ],
  'GR': [
    ('Афины · Парфенон', 'temple 50 97 51'),
    ('Санторини · синие купола', 'dome 63 43 58 bell 27 19 74 hall 34 51 24'),
  ],
  'HK': [
    ('Гонконг · Банк Китая', 'diamond 55 40 97 glass 23 19 48'),
    ('Гонконг · баухиния', 'flower 50 73 80'),
  ],
  'HR': [
    ('Дубровник · стены', 'fort 50 110 39 keep 72 32 59'),
    ('Пула · амфитеатр', 'colosseum 50 108 46'),
  ],
  'HU': [
    (
      'Будапешт · парламент',
      'palace 50 111 33 dome 50 34 78 spire 18 10 56 spire 82 10 56',
    ),
    ('Будапешт · Цепной мост', 'lift 50 118 48'),
  ],
  'ID': [
    ('Джакарта · Монас', 'liberty 50 42 94'),
    ('Боробудур', 'stupa 50 102 74'),
  ],
  'IE': [
    ('Дублин · Монумент света', 'obelisk 50 8 100 hall 19 36 24 hall 77 42 31'),
    ('Кашел · скала королей', 'fort 53 85 39 roof 20 13 80 gabled 59 41 66'),
  ],
  'IL': [
    ('Иерусалим · Купол Скалы', 'dome 50 62 68 fort 50 114 22'),
    ('Тель-Авив · Азриэли', 'glass 20 26 63 glass 52 28 84 diamond 79 21 70'),
  ],
  'IN': [
    (
      'Агра · Тадж-Махал',
      'minaret 9 8 59 minaret 91 8 59 hall 50 74 30 onion 50 44 82 dome 26 15 47 dome 74 15 47',
    ),
    ('Мумбаи · Ворота Индии', 'arch 50 70 54 turret 20 12 62 turret 80 12 62'),
  ],
  'IQ': [
    ('Багдад · арка Победы', 'bow 50 91 79'),
    ('Самарра · минарет Мальвия', 'steps 50 73 82'),
  ],
  'IS': [
    ('Рейкьявик · Хадльгримскиркья', 'organ 50 84 93'),
    ('Киркьюфетль', 'peak 43 94 57'),
  ],
  'IT': [
    ('Рим · Колизей', 'rome 50 99 64'),
    ('Пиза · падающая башня', 'lean 50 34 83'),
  ],
  'JO': [
    ('Петра · Сокровищница', 'temple 50 72 54 turret 50 23 81'),
    ('Амман · цитадель', 'temple 46 83 63'),
  ],
  'JP': [
    ('Фудзи и тории', 'fuji 56 105 53 torii 37 55 66'),
    ('Токио · Токийская башня', 'tokyo 50 65 96'),
  ],
  'KE': [
    ('Найроби · KICC', 'keep 50 32 71 oval 50 48 82'),
    ('Гора Кения', 'peak 42 108 78'),
  ],
  'KG': [
    ('Бурана', 'taper 50 34 73'),
    ('Бишкек · Манас на коне', 'horse 50 71 77'),
  ],
  'KH': [
    ('Ангкор-Ват', 'stupa 21 29 55 stupa 79 29 55 stupa 50 43 84'),
    ('Пномпень · Монумент независимости', 'pagoda 50 44 87'),
  ],
  'KR': [
    ('Сеул · Намдэмун', 'fort 50 100 24 pagoda 50 74 65'),
    ('Сеул · Lotte World Tower', 'spear 50 36 98'),
  ],
  'KW': [
    ('Кувейтские башни', 'pearl 38 29 97 orb 69 26 74 mast 89 2 62'),
    ('Эль-Кувейт · башня Освобождения', 'radio 50 41 98'),
  ],
  'KZ': [
    ('Астана · Байтерек', 'orb 50 52 96'),
    ('Астана · Хан Шатыр', 'tent 50 99 70'),
  ],
  'LB': [
    (
      'Бейрут · мечеть Мухаммада аль-Амина',
      'dome 50 55 62 minaret 15 7 90 minaret 85 7 90',
    ),
    ('Баальбек · храм Вакха', 'temple 50 93 61'),
  ],
  'LK': [
    ('Коломбо · Лотосовая башня', 'flower 50 42 100'),
    ('Сигирия', 'mesa 50 88 66'),
  ],
  'LT': [
    ('Вильнюс · башня Гедимина', 'keep 50 57 53 mast 50 3 75'),
    ('Вильнюс · кафедральная площадь', 'temple 36 62 40 bell 82 17 80'),
  ],
  'LU': [
    ('Люксембург · мост Адольфа', 'bow 50 117 45'),
    (
      'Люксембург · форт Тюнген',
      'fort 50 84 34 turret 20 22 51 turret 50 22 51 turret 80 22 51',
    ),
  ],
  'LV': [
    ('Рига · памятник Свободы', 'liberty 50 36 96'),
    ('Рига · Дом Черноголовых', 'guild 32 38 62 guild 68 38 73'),
  ],
  'MA': [
    ('Касабланка · мечеть Хасана II', 'hall 43 71 32 minaret 78 15 96'),
    ('Марракеш · Баб-Агнау', 'arch 50 85 61'),
  ],
  'MD': [
    ('Кишинёв · Триумфальная арка', 'arch 50 59 65'),
    (
      'Сороки · крепость',
      'fort 50 94 40 keep 15 22 50 keep 50 25 57 keep 85 22 50',
    ),
  ],
  'ME': [
    (
      'Котор · собор Святого Трифона',
      'hall 50 64 40 bell 23 20 69 bell 77 20 73',
    ),
    ('Ловчен · мавзолей', 'peak 50 110 46 temple 50 38 66'),
  ],
  'MK': [
    ('Скопье · Каменный мост', 'aqueduct 50 112 32'),
    ('Охрид · Святой Иоанн Канео', 'gabled 49 61 38 turret 52 26 69'),
  ],
  'MN': [
    ('Улан-Батор · конный Чингисхан', 'horse 50 94 87'),
    ('Улан-Батор · Гандан', 'pagoda 50 84 74'),
  ],
  'MT': [
    ('Валлетта · Кармелитская базилика', 'dome 59 59 77 spire 20 13 83'),
    ('Валлетта · форт Сант-Эльмо', 'fort 50 115 33 keep 73 23 42'),
  ],
  'MU': [
    ('Ле-Морн-Брабан', 'mesa 50 92 65'),
    ('Порт-Луи · цитадель', 'fort 50 102 37 keep 23 24 49'),
  ],
  'MX': [
    ('Чичен-Ица · Кукулькан', 'steps 50 100 58'),
    ('Мехико · Ангел независимости', 'liberty 50 41 89'),
  ],
  'MY': [
    ('Куала-Лумпур · Петронас', 'twins 50 72 97'),
    ('Куала-Лумпур · Менара', 'radio 50 38 91'),
  ],
  'NG': [
    ('Лагос · мост Лекки-Икойи', 'cable 50 119 83'),
    (
      'Абуджа · национальная мечеть',
      'dome 50 53 62 minaret 15 7 87 minaret 85 7 87',
    ),
  ],
  'NL': [
    ('Киндердейк · мельница', 'mill 50 87 86'),
    (
      'Амстердам · дома на канале',
      'guild 18 29 60 guild 50 30 74 guild 82 27 55',
    ),
  ],
  'NO': [
    ('Осло · Оперный театр', 'slope 50 109 40'),
    ('Тромсё · Арктический собор', 'pyramid 50 76 77'),
  ],
  'NP': [
    ('Катманду · Боднатх', 'stupa 50 90 73'),
    ('Эверест', 'peak 50 123 92'),
  ],
  'NZ': [
    ('Окленд · Скай-Тауэр', 'radio 50 37 100'),
    ('Таранаки', 'fuji 50 116 67'),
  ],
  'OM': [
    ('Маскат · мечеть султана Кабуса', 'dome 46 62 65 minaret 84 10 92'),
    ('Низва · форт', 'keep 45 75 54 fort 77 39 34'),
  ],
  'PA': [
    ('Панама · мост Америк', 'bow 50 116 49'),
    ('Панама · башня F&F', 'twist 50 36 99'),
  ],
  'PE': [
    ('Мачу-Пикчу', 'peak 55 96 82 steps 41 88 27'),
    ('Лима · кафедральный собор', 'hall 50 79 39 bell 20 17 71 bell 80 17 71'),
  ],
  'PH': [
    ('Манила · памятник Рисалю', 'obelisk 50 22 79 steps 50 64 25'),
    ('Манила · собор', 'gabled 47 56 48 dome 52 35 65 bell 82 17 81'),
  ],
  'PK': [
    (
      'Исламабад · мечеть Фейсала',
      'tent 50 88 48 minaret 11 5 87 minaret 89 5 87',
    ),
    ('Лахор · Минар-э-Пакистан', 'lattice 50 43 94'),
  ],
  'PL': [
    ('Варшава · Дворец культуры и науки', 'stepped 50 79 95'),
    (
      'Краков · Мариацкий костёл',
      'gabled 50 46 50 spire 29 21 90 bell 70 22 71',
    ),
  ],
  'PR': [
    ('Сан-Хуан · Эль-Морро', 'fort 50 93 41 turret 76 15 64'),
    ('Сан-Хуан · Капитолий', 'temple 50 93 37 dome 50 31 69'),
  ],
  'PT': [
    ('Лиссабон · Белен', 'fort 47 86 29 keep 62 37 77'),
    ('Лиссабон · мост 25 Апреля', 'lift 50 114 62'),
  ],
  'QA': [
    ('Доха · Музей исламского искусства', 'steps 50 88 55 keep 50 24 71'),
    ('Доха · Башня Торнадо', 'twist 50 51 89'),
  ],
  'RO': [
    ('Бухарест · Дворец парламента', 'palace 50 105 54 palace 50 58 69'),
    ('Замок Бран', 'fort 50 88 34 roof 25 23 57 roof 58 34 79 roof 80 14 56'),
  ],
  'RS': [
    (
      'Белград · храм Святого Саввы',
      'dome 50 64 79 dome 21 22 46 dome 79 22 46',
    ),
    ('Белград · Авальская телебашня', 'radio 50 35 93'),
  ],
  'RU': [
    ('Москва · собор Василия Блаженного', 'original'),
    ('Москва · Спасская башня', 'original'),
  ],
  'SA': [
    ('Эр-Рияд · Kingdom Centre', 'keyhole 50 49 90'),
    ('Мекка · Часовая башня', 'stepped 50 84 54 clock 50 35 99'),
  ],
  'SE': [
    ('Стокгольм · ратуша', 'hall 51 86 30 bell 76 21 88'),
    ('Мальмё · Turning Torso', 'twist 50 34 89'),
  ],
  'SG': [
    ('Сингапур · Marina Bay Sands', 'marina 50 97 67'),
    (
      'Сингапур · Сады у залива',
      'garden 20 41 46 garden 77 44 57 garden 48 59 80',
    ),
  ],
  'SI': [
    ('Бледский остров', 'peak 50 86 27 gabled 43 36 43 spire 63 14 79'),
    ('Люблянский град', 'fort 50 96 41 keep 66 24 66 mast 66 3 79'),
  ],
  'SK': [
    ('Братиславский град', 'hall 50 80 47 roof 18 15 67 roof 82 15 67'),
    ('Братислава · мост СНП', 'cable 50 117 58 oval 43 29 67'),
  ],
  'TH': [
    ('Бангкок · Ват Арун', 'stupa 50 76 98'),
    ('Бангкок · Большой дворец', 'pagoda 50 94 58 spire 64 9 86'),
  ],
  'TN': [
    ('Карфаген · акведук', 'aqueduct 50 118 36'),
    ('Кайруан · Великая мечеть', 'hall 51 96 24 taper 31 26 72'),
  ],
  'TR': [
    ('Стамбул · Галатская башня', 'roof 50 42 86'),
    (
      'Стамбул · Голубая мечеть',
      'minaret 9 6 85 minaret 91 6 85 dome 50 68 64 minaret 23 5 75 minaret 77 5 75',
    ),
  ],
  'TW': [
    ('Тайбэй 101', 'taipei 50 43 99'),
    ('Тайбэй · мемориал Чан Кайши', 'pagoda 50 86 64'),
  ],
  'UA': [
    ('Киев · Золотые ворота', 'arch 50 61 51 turret 50 24 83'),
    (
      'Киев · Софийский собор',
      'hall 50 83 35 onion 26 21 60 onion 74 21 60 onion 50 27 79',
    ),
  ],
  'US': [
    ('Нью-Йорк · Статуя Свободы', 'original'),
    ('Сан-Франциско · Золотые Ворота', 'original'),
  ],
  'UY': [
    ('Монтевидео · Паласио Сальво', 'stepped 47 75 85 dome 47 17 95'),
    ('Пунта-дель-Эсте · Ла Мано', 'hands 50 93 66'),
  ],
  'UZ': [
    (
      'Самарканд · Регистан',
      'arch 50 48 70 dome 19 29 44 dome 81 29 44 minaret 6 6 72 minaret 94 6 72',
    ),
    ('Бухара · Калян', 'taper 50 28 93'),
  ],
  'VE': [
    ('Каракас · башни Парке Сентраль', 'glass 28 30 89 glass 72 30 89'),
    ('Маракайбо · мост Рафаэля Урданеты', 'cable 30 59 55 cable 75 59 55'),
  ],
  'VN': [
    ('Дананг · Золотой мост', 'golden 50 109 52'),
    ('Ханой · Башня Черепахи', 'pagoda 50 59 65'),
  ],
  'ZA': [
    ('Кейптаун · Столовая гора', 'mesa 50 117 54'),
    ('Йоханнесбург · башня Хиллброу', 'radio 50 25 88'),
  ],
};

// Cache paths, not raster images. Coordinates are normalized to a 100-unit square.
final _motifs = <String, Path>{};
final _assemblies = <String, List<(Path, double, double, double)>>{};
void _landmark(Canvas c, String recipe) {
  final parts = _assemblies.putIfAbsent(recipe, () {
    final a = recipe.split(' ');
    return [
      for (int n = 0; n < a.length; n += 4)
        (
          _motifs.putIfAbsent(a[n], () => _shape(a[n])),
          double.parse(a[n + 1]),
          double.parse(a[n + 2]),
          double.parse(a[n + 3]),
        ),
    ];
  });
  final paint = Paint();
  for (final (path, x, w, h) in parts) {
    c.save();
    c.translate(100 + (x - 50 - w / 2) * 1.62, 220 - h * 1.78);
    c.scale(w * .0162, h * .0178);
    c.drawPath(path, paint..color = const Color(0xff141451));
    c.restore();
  }
}

Path _shape(String kind) {
  final p = Path();
  void r(double x, double y, double w, double h) =>
      p.addRect(Rect.fromLTWH(x, y, w, h));
  void dot(double x, double y, double w, double h) =>
      p.addOval(Rect.fromCenter(center: Offset(x, y), width: w, height: h));
  void poly(List<double> v) {
    final a = Path()..moveTo(v[0], v[1]);
    for (int i = 2; i < v.length; i += 2) {
      a.lineTo(v[i], v[i + 1]);
    }
    a.close();
    p.addPath(a, Offset.zero);
  }

  void tip(double x, double y, double w, double h) =>
      poly([x, y, x + w / 2, y - h, x + w, y]);
  void cut(double x, double y, double w, double h) {
    final orig = Path.from(p);
    p.reset();
    p.addPath(
      Path.combine(
        PathOperation.difference,
        orig,
        Path()..addRect(Rect.fromLTWH(x, y, w, h)),
      ),
      Offset.zero,
    );
  }

  void hole(double x, double y, double w, double h) {
    final orig = Path.from(p);
    p.reset();
    p.addPath(
      Path.combine(
        PathOperation.difference,
        orig,
        Path()..addOval(Rect.fromLTWH(x, y, w, h)),
      ),
      Offset.zero,
    );
  }

  void pole(double x) {
    r(x, 5, 6, 95);
    r(x - 3, 13, 12, 4);
  }

  void rows(int n, int m, double top) {
    for (int j = 0; j < m; j++) {
      for (int k = 0; k < n; k++) {
        cut(
          9 + 82 * k / n,
          top + j * (93 - top) / m,
          40 / n,
          (93 - top) * .48 / m,
        );
      }
    }
  }

  switch (kind) {
    case 'tirana':
      poly([0, 91, 42, 18, 58, 18, 100, 91, 100, 100, 0, 100]);
      r(48, 0, 3, 18);
      for (int k = 0; k < 8; k++) {
        final y = 28.0 + 8 * k;
        cut(45.0 - 3 * k, y, 10.0 + 6 * k, 3);
      }
      for (int j = 0; j < 3; j++) {
        cut(35 + j * 12, 77, 6, 24);
      }
    case 'crystal':
      poly([4, 33, 27, 6, 73, 6, 96, 33, 87, 74, 65, 91, 35, 91, 13, 74]);
      r(0, 89, 100, 11);
      cut(18, 34, 64, 3);
      cut(27, 65, 46, 3);
      cut(31, 20, 2, 59);
      cut(68, 20, 2, 59);
    case 'rome':
      p
        ..moveTo(0, 100)
        ..lineTo(0, 17)
        ..quadraticBezierTo(10, 1, 39, 2)
        ..lineTo(57, 2)
        ..lineTo(57, 16)
        ..lineTo(65, 16)
        ..lineTo(65, 28)
        ..lineTo(76, 28)
        ..lineTo(76, 39)
        ..lineTo(99, 43)
        ..lineTo(99, 100)
        ..close();
      for (int n = 0; n < 9; n++) {
        final x = 3.0 + 10.7 * n;
        for (int j = 0; j < 3; j++) {
          final y = 24.0 + 25 * j + .6 * (n - 4) * (n - 4);
          if (n > 4 && j == 0) {
            continue;
          }
          hole(x, y, 7, 13);
          cut(x, y + 6, 7, 13);
        }
      }
    case 'tokyo':
      r(48, 0, 4, 36);
      r(40, 29, 20, 5);
      r(26, 57, 48, 6);
      poly([
        2,
        100,
        34,
        60,
        46,
        30,
        54,
        30,
        66,
        60,
        98,
        100,
        80,
        100,
        58,
        65,
        42,
        65,
        20,
        100,
      ]);
      hole(30, 75, 40, 60);
      cut(47, 42, 6, 12);
    case 'garden':
      dot(50, 9, 100, 16);
      r(41, 36, 18, 64);
      for (int k = 0; k < 7; k++) {
        poly([k * 14.0, 9, k * 14.0 + 6, 9, 54, 54, 46, 54]);
      }
    case 'golden':
      r(0, 40, 100, 7);
      for (final x in [9.0, 59.0]) {
        dot(x + 16, 69, 32, 63);
        for (int j = 0; j < 5; j++) {
          final y = 7 + (j - 2) * (j - 2) * 5.0;
          r(x + 7 * j, y, 5, 69 - y);
          dot(x + 7 * j + 2.5, y, 5, 9);
        }
      }
    case 'horse':
      poly([
        4,
        40,
        48,
        40,
        62,
        27,
        75,
        25,
        76,
        15,
        82,
        25,
        98,
        34,
        94,
        40,
        80,
        36,
        73,
        55,
        59,
        62,
        34,
        61,
        24,
        80,
        17,
        80,
        21,
        54,
        10,
        49,
        1,
        59,
      ]);
      poly([48, 54, 75, 58, 86, 75, 80, 75, 69, 65, 48, 64]);
      dot(47, 10, 12, 13);
      poly([43, 15, 52, 15, 55, 26, 67, 30, 65, 33, 51, 30, 47, 45, 34, 43]);
      r(7, 80, 81, 20);
    case 'lean':
      for (int j = 0; j < 7; j++) {
        final x = 31 - j * 4.0, y = 12 + j * 12.7;
        r(x, y, 62, 13);
        r(x - 4, y, 70, 2);
        for (int n = 0; n < 5; n++) {
          cut(x + 4 + n * 12, y + 4, 6, 6);
        }
      }
      r(41, 2, 41, 12);
      r(37, 1, 49, 3);
    case 'needle':
      for (int j = 0; j < 9; j++) {
        r(3 + j * 5.7, 92 - j * 9, 93 - j * 10.4, 8 + j * 9);
      }
      r(49, 0, 3, 42);
    case 'sail':
      p
        ..moveTo(28, 100)
        ..lineTo(28, 0)
        ..lineTo(32, 0)
        ..lineTo(32, 8)
        ..quadraticBezierTo(130, 58, 87, 100)
        ..close();
      r(7, 22, 44, 4);
      r(0, 96, 98, 4);
      for (int j = 0; j < 6; j++) {
        cut(36, 39 + j * 9, 22 + j * 5, 2);
      }
    case 'pyramid':
    case 'fuji':
    case 'tent':
      poly(
        kind == 'fuji'
            ? [0, 100, 24, 65, 44, 3, 56, 3, 76, 65, 100, 100]
            : kind == 'tent'
            ? [0, 100, 26, 69, 61, 0, 70, 53, 100, 100]
            : [0, 100, 50, 0, 100, 100],
      );
      if (kind == 'pyramid') {
        for (int k = -1; k <= 1; k++) {
          p.addPath(
            Path()..addRect(Rect.fromLTWH(45 + k * 8, 83, 4, 17)),
            Offset.zero,
          );
        }
      }
    case 'peak':
      poly([
        0,
        100,
        12,
        70,
        22,
        73,
        44,
        17,
        53,
        1,
        69,
        32,
        74,
        57,
        80,
        54,
        100,
        100,
      ]);
    case 'mesa':
      poly([
        0,
        100,
        12,
        61,
        23,
        54,
        27,
        6,
        39,
        9,
        65,
        3,
        73,
        8,
        79,
        51,
        87,
        66,
        100,
        100,
      ]);
    case 'slope':
      poly([0, 96, 22, 47, 45, 36, 45, 3, 74, 22, 74, 52, 100, 100, 0, 100]);
    case 'fort':
    case 'keep':
    case 'crown':
      r(4, 10, 92, 90);
      for (int k = 0; k < 6; k++) {
        r(2 + k * 17, 0, 10, 14);
      }
      r(0, 14, 100, 5);
      rows(4, 2, 30);
    case 'roof':
    case 'turret':
    case 'bell':
    case 'spire':
    case 'clock':
      final y = kind == 'spire'
          ? 55.0
          : kind == 'clock'
          ? 35.0
          : 30.0;
      r(14, y, 72, 100 - y);
      tip(0, y, 100, y);
      r(4, y + 4, 92, 3);
      if (kind == 'bell' || kind == 'turret') {
        dot(50, 22, 79, 29);
        r(46, 0, 8, 12);
      }
      if (kind == 'clock') {
        hole(23, 46, 54, 13);
        r(49, 48, 3, 6);
        r(49, 53, 16, 1);
      } else {
        cut(30, y + 11, 12, 11);
        cut(58, y + 11, 12, 11);
      }
    case 'minaret':
    case 'mast':
      r(38, 1, 24, 99);
      if (kind == 'minaret') {
        tip(14, 22, 72, 22);
        r(0, 24, 100, 4);
        r(8, 41, 84, 3);
        r(16, 25, 68, 75);
      }
    case 'lattice':
    case 'taper':
    case 'obelisk':
      poly([5, 100, 33, 12, 50, 0, 67, 12, 95, 100]);
      if (kind == 'lattice') {
        r(13, 64, 74, 4);
        hole(32, 76, 36, 50);
        r(22, 39, 56, 4);
      }
      if (kind == 'taper') {
        r(24, 7, 52, 8);
        r(21, 24, 58, 3);
      }
    case 'shell':
      for (int k = 0; k < 3; k++) {
        final x = k * 28.0;
        p
          ..moveTo(x + 2, 97)
          ..quadraticBezierTo(x, 65, x + 40, 4 + k * 13)
          ..quadraticBezierTo(x + 24, 57, x + 33, 97)
          ..close();
      }
      r(0, 94, 100, 6);
    case 'bow':
    case 'hump':
      if (kind == 'hump') {
        p
          ..moveTo(0, 40)
          ..quadraticBezierTo(50, -19, 100, 40)
          ..lineTo(100, 100)
          ..lineTo(0, 100)
          ..close();
        hole(10, 32, 80, 142);
      } else {
        dot(50, 79, 99, 150);
        hole(6, 14, 88, 137);
        cut(0, 96, 100, 65);
        r(0, 66, 100, 9);
        for (int k = 1; k < 10; k++) {
          r(
            k * 10,
            15 + (k - 5) * (k - 5) * 1.43,
            2,
            52 - (k - 5) * (k - 5) * 1.43,
          );
        }
      }
    case 'lift':
    case 'cable':
      r(0, 74, 100, 7);
      pole(24);
      if (kind == 'lift') {
        pole(72);
        r(24, 19, 53, 6);
      }
      for (int k = 0; k < 10; k++) {
        final x = k * 11.0;
        final base = kind == 'lift' && k >= 5 ? 75.0 : 27.0;
        poly([x, 76, x + 2, 76, base, 14]);
      }
    case 'gate':
    case 'temple':
    case 'hall':
      for (int k = 0; k < 6; k++) {
        r(8 + k * 15, 38, 9, 62);
      }
      r(2, 31, 96, 13);
      r(0, 94, 100, 6);
      if (kind == 'gate') {
        r(0, 23, 100, 6);
        r(10, 21, 80, 11);
        for (int k = 0; k < 4; k++) {
          dot(37 + k * 9, 14, 8, 17);
        }
        r(48, 0, 4, 22);
      } else {
        tip(0, 32, 100, 32);
      }
      if (kind == 'hall') {
        r(2, 56, 96, 44);
      }
    case 'aqueduct':
    case 'colosseum':
    case 'arch':
      r(0, 8, 100, 92);
      r(0, 1, 100, 5);
      if (kind == 'arch') {
        hole(26, 35, 48, 48);
        cut(26, 58, 48, 50);
      } else {
        for (int j = 0; j < 5; j++) {
          hole(4 + j * 19, 28, 16, 45);
          cut(4 + j * 19, 48, 16, 55);
        }
      }
      if (kind == 'colosseum') {
        r(0, 57, 100, 8);
        r(0, 90, 100, 10);
        rows(7, 1, 12);
      }
    case 'dome':
    case 'onion':
      r(8, 53, 84, 47);
      dot(50, 53, 94, 76);
      r(47, 1, 6, 17);
      if (kind == 'onion') {
        tip(10, 38, 80, 36);
        r(21, 77, 58, 23);
      }
      rows(4, 1, 71);
    case 'kiosk':
      r(36, 41, 28, 59);
      dot(50, 34, 93, 54);
      r(0, 43, 100, 8);
      r(22, 94, 56, 6);
      r(48, 0, 4, 16);
    case 'oval':
      dot(50, 36, 100, 72);
      r(8, 39, 84, 61);
      rows(7, 2, 34);
    case 'pagoda':
    case 'stupa':
    case 'steps':
    case 'stepped':
    case 'organ':
    case 'taipei':
      for (int k = 0; k < 6; k++) {
        final w = kind == 'taipei' ? 80.0 : 98.0 - k * 14;
        final y = 100.0 - k * 14;
        r(50 - w * .45, y - 14, w * .9, 15);
        if (kind == 'pagoda' || kind == 'taipei') {
          poly([
            50 - w * .52,
            y - 13,
            50,
            y - 22,
            50 + w * .52,
            y - 13,
            50 + w * .44,
            y - 9,
            50 - w * .44,
            y - 9,
          ]);
        }
        if (kind == 'organ') {
          cut(8 + k * 6.8, y - 7, 2, 105 - y);
          cut(90 - k * 6.8, y - 7, 2, 105 - y);
        }
      }
      r(48, 0, 4, 16);
      if (kind == 'steps') {
        r(39, 6, 22, 12);
      }
    case 'gabled':
    case 'guild':
    case 'palace':
      r(3, 34, 94, 66);
      if (kind == 'guild') {
        for (int j = 0; j < 4; j++) {
          r(9 + j * 10, 27 - j * 7, 82 - j * 20, 10);
        }
      } else if (kind == 'palace') {
        r(0, 26, 100, 9);
        r(22, 12, 56, 17);
        tip(29, 13, 42, 13);
      } else {
        tip(0, 36, 100, 36);
      }
      rows(kind == 'palace' ? 9 : 3, 3, 42);
    case 'radio':
    case 'pearl':
    case 'orb':
    case 'flower':
    case 'tree':
      r(42, 19, 16, 81);
      r(48, 0, 4, 20);
      poly([20, 100, 49, 66, 80, 100]);
      if (kind == 'tree' || kind == 'flower') {
        for (int j = -2; j <= 2; j++) {
          poly([43, 57, 44 + j * 18, 16, 55 + j * 18, 9, 57, 57]);
        }
        dot(50, 12, 98, 18);
      } else {
        dot(50, 29, 79, kind == 'orb' ? 40 : 23);
        if (kind == 'pearl') {
          dot(50, 73, 92, 20);
        }
        if (kind == 'radio') {
          r(3, 30, 94, 4);
        }
      }
    case 'diamond':
    case 'glass':
    case 'spear':
    case 'keyhole':
    case 'twist':
      if (kind == 'twist') {
        for (int j = 0; j < 9; j++) {
          r(14 + 12 * math.sin(j * .7), j * 11, 72, 10.5);
        }
      } else if (kind == 'spear') {
        p
          ..moveTo(4, 100)
          ..quadraticBezierTo(0, 45, 62, 0)
          ..quadraticBezierTo(97, 24, 94, 100)
          ..close();
      } else {
        r(8, 17, 84, 83);
        if (kind == 'diamond') {
          poly([8, 18, 8, 1, 92, 17, 92, 20]);
        } else {
          r(8, 2, 84, 17);
        }
        if (kind == 'keyhole') {
          hole(17, -30, 66, 65);
        } else {
          rows(3, 7, 24);
        }
      }
    case 'marina':
      for (int n = 0; n < 3; n++) {
        r(9 + n * 32, 19, 16, 81);
      }
      dot(50, 14, 100, 22);
      r(9, 18, 82, 10);
    case 'twins':
      for (final x in [24.0, 76.0]) {
        r(x - 18, 34, 36, 66);
        r(x - 13, 21, 26, 21);
        tip(x - 10, 23, 20, 23);
        for (int j = 0; j < 9; j++) {
          r(x - 21, 35 + j * 7, 42, 2);
        }
      }
      r(39, 57, 22, 5);
    case 'wheel':
    case 'atom':
      if (kind == 'wheel') {
        dot(50, 44, 87, 87);
        hole(10, 4, 80, 80);
      }
      for (int j = 0; j < 8; j++) {
        final a = j * math.pi / 4,
            x = 50 + 39 * math.cos(a),
            y = 45 + 39 * math.sin(a);
        poly([49, 42, 51, 48, x + 1, y, x - 1, y]);
        dot(x, y, kind == 'atom' ? 17 : 7, kind == 'atom' ? 17 : 7);
      }
      dot(50, 45, 17, 17);
      poly([21, 100, 50, 45, 79, 100]);
    case 'torii':
      r(0, 9, 100, 8);
      r(11, 26, 78, 6);
      r(19, 15, 7, 85);
      r(74, 15, 7, 85);
      r(47, 15, 6, 15);
    case 'mill':
      poly([28, 100, 41, 46, 59, 46, 72, 100]);
      for (int j = 0; j < 4; j++) {
        final a = .68 + j * math.pi / 2;
        final x = 50 + 48 * math.cos(a), y = 45 + 48 * math.sin(a);
        poly([50, 45, x, y, x - 9 * math.sin(a), y + 9 * math.cos(a)]);
      }
    case 'christ':
      dot(50, 9, 13, 15);
      poly([0, 16, 100, 16, 96, 24, 60, 29, 65, 94, 35, 94, 40, 29, 4, 24]);
      r(26, 91, 48, 9);
    case 'moai':
      poly([
        16,
        99,
        28,
        69,
        16,
        63,
        12,
        47,
        2,
        47,
        17,
        25,
        13,
        6,
        71,
        0,
        75,
        47,
        65,
        70,
        98,
        100,
      ]);
      cut(13, 22, 34, 6);
    case 'hands':
      for (int k = 0; k < 5; k++) {
        final y = (k - 2) * (k - 2) * 7.0;
        r(8 + k * 18, y + 9, 13, 91 - y);
        dot(14 + k * 18, y + 9, 13, 16);
      }
      r(0, 66, 100, 10);
    case 'rider':
      dot(45, 50, 72, 34);
      dot(45, 11, 14, 16);
      r(38, 17, 17, 33);
      poly([63, 48, 72, 13, 99, 35, 79, 34, 77, 52]);
      r(17, 57, 7, 32);
      r(66, 57, 7, 32);
      r(7, 84, 84, 16);
    case 'lotus':
      for (int j = -2; j <= 2; j++) {
        poly([32, 100, 50 + j * 24, 3 + 6 * j.abs().toDouble(), 68, 100]);
      }
    case 'liberty':
      r(34, 39, 32, 61);
      dot(50, 15, 18, 15);
      poly([8, 7, 50, 24, 92, 7, 58, 36, 66, 60, 34, 60, 42, 36]);
      r(12, 89, 76, 11);
    default:
      throw StateError('Unknown portal motif: $kind');
  }
  return p;
}

// Display only. Never change server selection, outbound names or routing.
// Only exact labels are eligible. No guessing from the description or host.
String? portalDisplayCountry(String name, {String flag = ''}) {
  final key = name.trim().toLowerCase();
  final iso = flag.trim().toUpperCase();
  if (portalAtlas.containsKey(iso)) return iso;
  if (portalAtlas.containsKey(name.trim())) return name.trim();
  return _countryLabels[key];
}

const _countryLabels = <String, String>{
  'оаэ': 'AE',
  'албания': 'AL',
  'австралия': 'AU',
  'босния и герцеговина': 'BA',
  'болгария': 'BG',
  'бразилия': 'BR',
  'канада': 'CA',
  'швейцария': 'CH',
  'чили': 'CL',
  'китай': 'CN',
  'чехия': 'CZ',
  'германия': 'DE',
  'эстония': 'EE',
  'финляндия': 'FI',
  'франция': 'FR',
  'великобритания': 'GB',
  'гонконг (сар)': 'HK',
  'индия': 'IN',
  'италия': 'IT',
  'япония': 'JP',
  'киргизия': 'KG',
  'республика корея': 'KR',
  'казахстан': 'KZ',
  'латвия': 'LV',
  'северная македония': 'MK',
  'малайзия': 'MY',
  'нидерланды': 'NL',
  'польша': 'PL',
  'румыния': 'RO',
  'россия': 'RU',
  'швеция': 'SE',
  'сингапур': 'SG',
  'турция': 'TR',
  'тайвань': 'TW',
  'соединенные штаты': 'US',
  'вьетнам': 'VN',
  'южно-африканская республика': 'ZA',
  'аргентина': 'AR',
  'австрия': 'AT',
  'бельгия': 'BE',
  'колумбия': 'CO',
  'коста-рика': 'CR',
  'хорватия': 'HR',
  'кипр': 'CY',
  'дания': 'DK',
  'испания': 'ES',
  'грузия': 'GE',
  'греция': 'GR',
  'венгрия': 'HU',
  'исландия': 'IS',
  'индонезия': 'ID',
  'ирландия': 'IE',
  'израиль': 'IL',
  'литва': 'LT',
  'люксембург': 'LU',
  'мексика': 'MX',
  'молдова': 'MD',
  'новая зеландия': 'NZ',
  'норвегия': 'NO',
  'перу': 'PE',
  'португалия': 'PT',
  'сербия': 'RS',
  'словакия': 'SK',
  'словения': 'SI',
  'таиланд': 'TH',
  'украина': 'UA',
  'армения': 'AM',
  'азербайджан': 'AZ',
  'бангладеш': 'BD',
  'бахрейн': 'BH',
  'беларусь': 'BY',
  'камбоджа': 'KH',
  'египет': 'EG',
  'саудовская аравия': 'SA',
  'катар': 'QA',
  'кувейт': 'KW',
  'оман': 'OM',
  'пакистан': 'PK',
  'филиппины': 'PH',
  'шри-ланка': 'LK',
  'непал': 'NP',
  'монголия': 'MN',
  'узбекистан': 'UZ',
  'черногория': 'ME',
  'мальта': 'MT',
  'марокко': 'MA',
  'кения': 'KE',
  'нигерия': 'NG',
  'алжир': 'DZ',
  'тунис': 'TN',
  'маврикий': 'MU',
  'панама': 'PA',
  'эквадор': 'EC',
  'уругвай': 'UY',
  'венесуэла': 'VE',
  'доминиканская республика': 'DO',
  'пуэрто-рико': 'PR',
  'иордания': 'JO',
  'ливан': 'LB',
  'ирак': 'IQ',
  'европейский союз': 'EU',
  'united arab emirates': 'AE',
  'albania': 'AL',
  'australia': 'AU',
  'bosnia & herzegovina': 'BA',
  'bulgaria': 'BG',
  'brazil': 'BR',
  'canada': 'CA',
  'switzerland': 'CH',
  'chile': 'CL',
  'china': 'CN',
  'czechia': 'CZ',
  'germany': 'DE',
  'estonia': 'EE',
  'finland': 'FI',
  'france': 'FR',
  'united kingdom': 'GB',
  'hong kong sar china': 'HK',
  'india': 'IN',
  'italy': 'IT',
  'japan': 'JP',
  'kyrgyzstan': 'KG',
  'south korea': 'KR',
  'kazakhstan': 'KZ',
  'latvia': 'LV',
  'north macedonia': 'MK',
  'malaysia': 'MY',
  'netherlands': 'NL',
  'poland': 'PL',
  'romania': 'RO',
  'russia': 'RU',
  'sweden': 'SE',
  'singapore': 'SG',
  'türkiye': 'TR',
  'taiwan': 'TW',
  'united states': 'US',
  'vietnam': 'VN',
  'south africa': 'ZA',
  'argentina': 'AR',
  'austria': 'AT',
  'belgium': 'BE',
  'colombia': 'CO',
  'costa rica': 'CR',
  'croatia': 'HR',
  'cyprus': 'CY',
  'denmark': 'DK',
  'spain': 'ES',
  'georgia': 'GE',
  'greece': 'GR',
  'hungary': 'HU',
  'iceland': 'IS',
  'indonesia': 'ID',
  'ireland': 'IE',
  'israel': 'IL',
  'lithuania': 'LT',
  'luxembourg': 'LU',
  'mexico': 'MX',
  'moldova': 'MD',
  'new zealand': 'NZ',
  'norway': 'NO',
  'peru': 'PE',
  'portugal': 'PT',
  'serbia': 'RS',
  'slovakia': 'SK',
  'slovenia': 'SI',
  'thailand': 'TH',
  'ukraine': 'UA',
  'armenia': 'AM',
  'azerbaijan': 'AZ',
  'bangladesh': 'BD',
  'bahrain': 'BH',
  'belarus': 'BY',
  'cambodia': 'KH',
  'egypt': 'EG',
  'saudi arabia': 'SA',
  'qatar': 'QA',
  'kuwait': 'KW',
  'oman': 'OM',
  'pakistan': 'PK',
  'philippines': 'PH',
  'sri lanka': 'LK',
  'nepal': 'NP',
  'mongolia': 'MN',
  'uzbekistan': 'UZ',
  'montenegro': 'ME',
  'malta': 'MT',
  'morocco': 'MA',
  'kenya': 'KE',
  'nigeria': 'NG',
  'algeria': 'DZ',
  'tunisia': 'TN',
  'mauritius': 'MU',
  'panama': 'PA',
  'ecuador': 'EC',
  'uruguay': 'UY',
  'venezuela': 'VE',
  'dominican republic': 'DO',
  'puerto rico': 'PR',
  'jordan': 'JO',
  'lebanon': 'LB',
  'iraq': 'IQ',
  'european union': 'EU',
  'дубай': 'AE',
  'dubai': 'AE',
  'uae': 'AE',
  'emirates': 'AE',
  'united states of america': 'US',
  'usa': 'US',
  'uk': 'GB',
  'британия': 'GB',
  'turkey': 'TR',
  'hong kong': 'HK',
  'гонконг': 'HK',
  'южная корея': 'KR',
  'молдавия': 'MD',
  'македония': 'MK',
  'босния': 'BA',
  'кыргызстан': 'KG',
};
