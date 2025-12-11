import 'dart:math';

/// Utilidad para calcular el recorrido de posiciones basado en distancias y ángulos.
class PositionCalculator {
  /// Calcula el recorrido acumulado aplicando un origen (ancla) opcional.
  ///
  /// [dydUnidas]: fila 0 = distancias de cada paso; fila 1 = ángulos en grados.
  /// [originX]/[originY]: punto de partida en metros para anclar el recorrido.
  static List<List<double>> calcularRecorrido(
    List<List<double>> dydUnidas, {
    List<bool>? clampX,
    List<bool>? clampY,
    double originX = 0.0,
    double originY = 0.0,
  }) {
    if (dydUnidas.isEmpty ||
        dydUnidas.length < 2 ||
        dydUnidas[0].isEmpty ||
        dydUnidas[1].isEmpty) {
      return [[], []];
    }

    if (dydUnidas[0].length != dydUnidas[1].length) {
      return [[], []];
    }

    final length = dydUnidas[0].length;
    final xy = List.generate(2, (_) => List.filled(length, 0.0));
    final theta = List.filled(length, 0.0);

    if (length > 0) {
      xy[0][0] = dydUnidas[0][0];
      xy[1][0] = dydUnidas[1][0];
    }

    var contCiclos = 1;
    for (int n = 1; n < length; n++) {
      if (dydUnidas[0][n] != 0 && contCiclos < length) {
        xy[0][contCiclos] = dydUnidas[0][n];
        xy[1][contCiclos] = dydUnidas[1][n];
        contCiclos++;
      }
    }

    for (int n = 0; n < length; n++) {
      double angle = xy[1][n];
      if (!angle.isFinite) angle = 0.0;
      theta[n] = angle * pi / 180;

      double rAux = xy[0][n];
      if (!rAux.isFinite) rAux = 0.0;

      final blockedX = clampX != null && n < clampX.length && clampX[n];
      final blockedY = clampY != null && n < clampY.length && clampY[n];
      final xCoord = blockedX ? 0.0 : rAux * sin(theta[n]);
      final yCoord = blockedY ? 0.0 : rAux * cos(theta[n]);

      xy[0][n] = xCoord.isFinite ? xCoord : 0.0;
      xy[1][n] = yCoord.isFinite ? yCoord : 0.0;
    }

    // Aplicar origen al primer punto
    if (length > 0) {
      xy[0][0] += originX;
      xy[1][0] += originY;
    }

    for (int n = 1; n < length; n++) {
      final prevX = xy[0][n - 1];
      final prevY = xy[1][n - 1];
      final incX = xy[0][n];
      final incY = xy[1][n];

      if (incX == 0.0 && incY == 0.0) {
        xy[0][n] = prevX;
        xy[1][n] = prevY;
      } else {
        xy[0][n] = prevX + incX;
        xy[1][n] = prevY + incY;
      }
    }

    return xy;
  }

  /// Versión simplificada que acepta listas separadas y aplica ancla opcional.
  static Map<String, List<double>> calcularRecorridoSimple(
    List<double> distancias,
    List<double> angulos, {
    List<bool>? clampX,
    List<bool>? clampY,
    double originX = 0.0,
    double originY = 0.0,
  }) {
    if (distancias.isEmpty ||
        angulos.isEmpty ||
        distancias.length != angulos.length) {
      return {'x': <double>[], 'y': <double>[]};
    }

    final resultado = calcularRecorrido(
      [List<double>.from(distancias), List<double>.from(angulos)],
      clampX: clampX,
      clampY: clampY,
      originX: originX,
      originY: originY,
    );

    return {'x': resultado[0], 'y': resultado[1]};
  }

  /// Suma de distancias válidas.
  static double calcularDistanciaTotal(List<double> distancias) {
    double total = 0.0;
    for (final d in distancias) {
      if (d != 0) total += d;
    }
    return total;
  }

  /// Posición final del recorrido.
  static Map<String, double> obtenerPosicionFinal(
    List<List<double>> recorrido,
  ) {
    if (recorrido.isEmpty ||
        recorrido.length < 2 ||
        recorrido[0].isEmpty ||
        recorrido[1].isEmpty ||
        recorrido[0].length != recorrido[1].length) {
      return {'x': 0.0, 'y': 0.0, 'distancia': 0.0};
    }

    double xFinal = 0.0;
    double yFinal = 0.0;
    final minLength =
        recorrido[0].length < recorrido[1].length ? recorrido[0].length : recorrido[1].length;

    for (int i = minLength - 1; i >= 0; i--) {
      if (recorrido[0][i] != 0 || recorrido[1][i] != 0) {
        xFinal = recorrido[0][i];
        yFinal = recorrido[1][i];
        break;
      }
    }

    double distanciaDesdeOrigen = sqrt(xFinal * xFinal + yFinal * yFinal);
    if (!distanciaDesdeOrigen.isFinite) distanciaDesdeOrigen = 0.0;

    return {'x': xFinal, 'y': yFinal, 'distancia': distanciaDesdeOrigen};
  }
}
