class Denominations {
  static const List<String> labels = [
    'billete_100',
    'billete_1000',
    'billete_20',
    'billete_200',
    'billete_50',
    'billete_500',
    'peso_1',
    'peso_10',
    'peso_2',
    'peso_5',
  ];

  static const Map<String, int> values = {
    'billete_100': 100,
    'billete_1000': 1000,
    'billete_20': 20,
    'billete_200': 200,
    'billete_50': 50,
    'billete_500': 500,
    'peso_1': 1,
    'peso_10': 10,
    'peso_2': 2,
    'peso_5': 5,
  };

  static String readableName(String label) {
    final value = values[label];

    if (value == null) {
      return 'Dinero no identificado';
    }

    if (label.startsWith('billete')) {
      return 'Billete de $value pesos';
    }

    return 'Moneda de $value pesos';
  }
}
