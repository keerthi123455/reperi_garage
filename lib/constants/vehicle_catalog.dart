/// Brands and models shown in the "Add vehicle" / "Edit vehicle" sheet
/// (lib/widgets/vehicle_form_sheet.dart).
///
/// Plain data, India market. Models are listed most-popular first and
/// include older models that are still common on the road. Anything
/// missing can still be typed in the sheet ("Other brand" / "My model
/// isn't listed"), so this list never blocks a customer.
///
/// Brand names here are what gets saved in vehicles.car_brand — keep the
/// existing spellings ('Maruti Suzuki', 'Mercedes', …) so older vehicles
/// still match.
class VehicleCatalog {
  VehicleCatalog._();

  static const String car = 'four_wheeler';
  static const String bike = 'two_wheeler';

  /// Shown first, in this order, as big tiles.
  static const List<String> popularCarBrands = [
    'Maruti Suzuki', 'Hyundai', 'Tata', 'Mahindra',
    'Toyota', 'Kia', 'Honda', 'MG',
  ];

  static const List<String> popularBikeBrands = [
    'Honda', 'Hero', 'Bajaj', 'TVS',
    'Royal Enfield', 'Yamaha', 'Suzuki', 'Ather',
  ];

  static const Map<String, List<String>> carModels = {
    'Maruti Suzuki': [
      'Swift', 'Baleno', 'Dzire', 'WagonR', 'Brezza', 'Fronx', 'Ertiga',
      'Alto K10', 'Alto 800', 'Celerio', 'S-Presso', 'Grand Vitara', 'XL6',
      'Ignis', 'Ciaz', 'Eeco', 'Jimny', 'Invicto', 'Victoris', 'e Vitara',
      'Ritz', 'Zen Estilo', 'Zen', 'A-Star', 'S-Cross', 'Omni', 'Gypsy', 'Esteem',
    ],
    'Hyundai': [
      'Creta', 'i20', 'Venue', 'Grand i10 Nios', 'Verna', 'Exter', 'Aura',
      'Alcazar', 'Tucson', 'Creta Electric', 'Ioniq 5', 'Kona Electric',
      'Santro', 'Grand i10', 'i10', 'Elite i20', 'Xcent', 'Eon', 'Santa Fe', 'Accent',
    ],
    'Tata': [
      'Nexon', 'Punch', 'Tiago', 'Altroz', 'Tigor', 'Harrier', 'Safari',
      'Curvv', 'Sierra', 'Nexon EV', 'Punch EV', 'Tiago EV', 'Tigor EV',
      'Curvv EV', 'Harrier EV', 'Indica', 'Indigo', 'Nano', 'Zest', 'Bolt',
      'Hexa', 'Sumo',
    ],
    'Mahindra': [
      'Scorpio N', 'Scorpio Classic', 'Thar', 'Thar Roxx', 'XUV700', 'XUV 3XO',
      'Bolero', 'Bolero Neo', 'XUV300', 'XUV500', 'XUV400', 'BE 6', 'XEV 9e',
      'Marazzo', 'KUV100', 'TUV300', 'Xylo', 'Quanto',
    ],
    'Toyota': [
      'Innova Crysta', 'Innova Hycross', 'Fortuner', 'Glanza',
      'Urban Cruiser Hyryder', 'Urban Cruiser Taisor', 'Rumion', 'Camry',
      'Hilux', 'Innova', 'Etios', 'Etios Liva', 'Corolla Altis', 'Vellfire',
      'Land Cruiser',
    ],
    'Kia': [
      'Seltos', 'Sonet', 'Carens', 'Syros', 'Carens Clavis', 'Carnival', 'EV6', 'EV9',
    ],
    'Honda': [
      'City', 'Amaze', 'Elevate', 'Jazz', 'WR-V', 'City Hybrid', 'Civic',
      'Brio', 'Mobilio', 'BR-V', 'Accord', 'CR-V',
    ],
    'MG': [
      'Hector', 'Hector Plus', 'Astor', 'Windsor EV', 'ZS EV', 'Comet EV', 'Gloster',
    ],
    'Volkswagen': ['Virtus', 'Taigun', 'Polo', 'Vento', 'Tiguan', 'Ameo'],
    'Skoda': ['Kushaq', 'Slavia', 'Kylaq', 'Octavia', 'Superb', 'Kodiaq', 'Rapid'],
    'Renault': ['Kwid', 'Triber', 'Kiger', 'Duster', 'Lodgy', 'Pulse', 'Scala'],
    'Nissan': ['Magnite', 'Micra', 'Sunny', 'Kicks', 'Terrano'],
    'Citroen': ['C3', 'C3 Aircross', 'Basalt', 'eC3', 'C5 Aircross'],
    'Ford': ['EcoSport', 'Figo', 'Aspire', 'Freestyle', 'Endeavour', 'Fiesta', 'Ikon'],
    'Chevrolet': ['Beat', 'Spark', 'Cruze', 'Sail', 'Enjoy', 'Tavera', 'Aveo'],
    'Fiat': ['Punto', 'Linea', 'Palio'],
    'Jeep': ['Compass', 'Meridian', 'Wrangler', 'Grand Cherokee'],
    'BYD': ['Atto 3', 'Seal', 'eMax 7', 'Sealion 7'],
    'BMW': [
      '3 Series', '5 Series', '7 Series', 'X1', 'X3', 'X5', 'X7',
      '2 Series Gran Coupe', 'i4', 'iX',
    ],
    'Mercedes': [
      'C-Class', 'E-Class', 'S-Class', 'A-Class', 'GLA', 'GLC', 'GLE', 'GLS', 'EQS',
    ],
    'Audi': ['A4', 'A6', 'Q3', 'Q5', 'Q7', 'A8', 'Q8', 'e-tron'],
    'Volvo': ['XC40', 'XC60', 'XC90', 'S60', 'S90'],
    'Lexus': ['ES', 'NX', 'RX', 'LX'],
    'Porsche': ['Cayenne', 'Macan', '911', 'Panamera', 'Taycan'],
    'Land Rover': ['Defender', 'Range Rover Evoque', 'Range Rover Velar', 'Discovery Sport', 'Range Rover'],
  };

  static const Map<String, List<String>> bikeModels = {
    'Honda': [
      'Activa', 'Shine', 'SP 125', 'Activa 125', 'Unicorn', 'Dio', 'Hornet 2.0',
      'CB350', 'Livo', 'Dream', 'Grazia', 'Aviator', 'CB200X',
    ],
    'Hero': [
      'Splendor Plus', 'HF Deluxe', 'Passion', 'Glamour', 'Super Splendor',
      'Xtreme 160R', 'Xpulse 200', 'Destini 125', 'Pleasure+', 'Maestro',
      'Karizma', 'Mavrick 440', 'Vida V1',
    ],
    'Bajaj': [
      'Pulsar 150', 'Pulsar NS200', 'Pulsar N160', 'Pulsar 220F', 'Platina',
      'CT 110', 'Avenger', 'Dominar 400', 'Chetak', 'Freedom 125', 'Discover',
    ],
    'TVS': [
      'Jupiter', 'Apache RTR 160', 'Ntorq 125', 'Raider 125', 'XL100',
      'Apache RTR 200', 'Apache RR 310', 'iQube', 'Sport', 'Star City+',
      'Radeon', 'Ronin', 'Scooty Pep+', 'Scooty Zest',
    ],
    'Royal Enfield': [
      'Classic 350', 'Bullet 350', 'Hunter 350', 'Meteor 350', 'Himalayan',
      'Interceptor 650', 'Continental GT 650', 'Scram 411', 'Super Meteor 650',
      'Guerrilla 450', 'Thunderbird',
    ],
    'Yamaha': [
      'FZ', 'FZS', 'R15', 'MT-15', 'Fascino', 'Ray ZR', 'Aerox 155', 'FZ-X', 'Saluto', 'SZ',
    ],
    'Suzuki': [
      'Access 125', 'Burgman Street', 'Gixxer', 'Gixxer SF', 'Avenis', 'V-Strom SX', 'Hayabusa',
    ],
    'Ather': ['450X', 'Rizta', '450S', '450 Apex'],
    'Ola Electric': ['S1 Pro', 'S1 Air', 'S1 X', 'Roadster'],
    'KTM': ['Duke 200', 'Duke 390', 'Duke 250', 'Duke 125', 'RC 200', 'RC 390', 'Adventure 390'],
    'Vespa': ['VXL', 'SXL', 'Urban Club', 'LX'],
    'Jawa': ['Jawa 42', 'Jawa 350', 'Perak'],
    'Yezdi': ['Roadster', 'Adventure', 'Scrambler'],
    'Kawasaki': ['Ninja 300', 'Ninja 650', 'Z900', 'Versys 650'],
    'Triumph': ['Speed 400', 'Scrambler 400 X'],
    'Harley-Davidson': ['X440'],
  };

  static Map<String, List<String>> _byType(String type) =>
      type == bike ? bikeModels : carModels;

  /// Popular brands for the big tiles.
  static List<String> popularBrands(String type) =>
      type == bike ? popularBikeBrands : popularCarBrands;

  /// Every brand we know for [type], A–Z.
  static List<String> allBrands(String type) =>
      _byType(type).keys.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

  /// True when [brand] is in our list for [type] (case-insensitive).
  static bool knowsBrand(String type, String brand) =>
      _byType(type).keys.any((b) => b.toLowerCase() == brand.trim().toLowerCase());

  /// The brand spelled the way our list spells it, or [brand] as typed.
  static String canonicalBrand(String type, String brand) {
    final t = brand.trim().toLowerCase();
    for (final b in _byType(type).keys) {
      if (b.toLowerCase() == t) return b;
    }
    return brand.trim();
  }

  /// Models for [brand] (empty when the brand isn't in our list).
  static List<String> models(String type, String brand) =>
      _byType(type)[canonicalBrand(type, brand)] ?? const [];
}

/// Indian number plates: formatting and a friendly check.
///
/// Saved without spaces ("KA05NH3827"); shown with spaces ("KA 05 NH 3827").
class PlateNumber {
  PlateNumber._();

  /// Longest plate without spaces: KA05ABC1234 (11).
  static const int maxLength = 11;

  /// Upper-case letters and digits only.
  static String compact(String input) =>
      input.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

  /// Puts a space wherever letters change to digits or back:
  /// KA05NH3827 → KA 05 NH 3827, 22BH1234AB → 22 BH 1234 AB.
  static String format(String input) {
    final c = compact(input);
    final out = StringBuffer();
    bool? lastWasDigit;
    for (final unit in c.codeUnits) {
      final isDigit = unit >= 48 && unit <= 57;
      if (lastWasDigit != null && isDigit != lastWasDigit) out.write(' ');
      out.writeCharCode(unit);
      lastWasDigit = isDigit;
    }
    return out.toString();
  }

  static final RegExp _standard = RegExp(r'^[A-Z]{2}[0-9]{1,2}[A-Z]{0,3}[0-9]{1,4}$');
  static final RegExp _bharat = RegExp(r'^[0-9]{2}BH[0-9]{4}[A-Z]{1,2}$');

  /// Lenient on purpose — it catches typos (missing state code, letters
  /// where digits go) without rejecting real but unusual plates.
  static bool isValid(String input) {
    final c = compact(input);
    if (c.length < 6) return false;
    return _standard.hasMatch(c) || _bharat.hasMatch(c);
  }
}
