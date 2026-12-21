import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/photo.dart';
import '../sources/photo_source.dart';

/// Offline place names: the nearest town of 5,000+ people, from GeoNames
/// (assets/places.tsv, see tool/make_places.py).  Coordinates never leave
/// the device.
class Places {
  Places._(this._names, this._country, this._lat, this._lon);

  final List<String> _names, _country;
  final Float32List _lat, _lon;

  static Future<Places>? _loaded;
  static Future<Places> get instance =>
      _loaded ??= rootBundle.loadString('assets/places.tsv', cache: false).then((t) => compute(parse, t));

  @visibleForTesting
  static Places parse(String tsv) {
    final countries = <String, String>{};
    final names = <String>[], country = <String>[];
    final lat = <double>[], lon = <double>[];
    for (final line in tsv.split('\n')) {
      final c = line.split('\t');
      if (line.startsWith('=')) {
        countries[c[0].substring(1)] = c[1];
      } else if (c.length == 4) {
        names.add(c[0]);
        country.add(countries[c[1]] ?? c[1]);
        lat.add(double.parse(c[2]));
        lon.add(double.parse(c[3]));
      }
    }
    return Places._(names, country, Float32List.fromList(lat), Float32List.fromList(lon));
  }

  /// "Monastir, Tunisia"; just the country when no town is within ~50 km.
  String? near(double lat, double lon) {
    final k = math.cos(lat * math.pi / 180);
    var best = -1;
    var bestD = double.infinity;
    for (var i = 0; i < _lat.length; i++) {
      final dy = _lat[i] - lat;
      var dx = (_lon[i] - lon).abs();
      if (dx > 180) dx = 360 - dx;
      dx *= k;
      final d = dx * dx + dy * dy;
      if (d < bestD) {
        bestD = d;
        best = i;
      }
    }
    if (best < 0) return null;
    return bestD > 0.2 ? _country[best] : '${_names[best]}, ${_country[best]}';
  }

  static final _byGroup = Expando<Future<String?>>();
  static final _byPhoto = Expando<Future<String?>>();
  static final _noGps = <String>{};

  /// Where [photo] was taken, if it carries GPS.
  static Future<String?> ofPhoto(Photo photo, PhotoSource source) => _byPhoto[photo] ??= () async {
    if (!photo.hasGps && _noGps.add(photo.id)) await source.loadLocation(photo);
    return photo.hasGps ? (await instance).near(photo.lat!, photo.lon!) : null;
  }();

  /// Where [group] was taken, from its first photo with GPS.  Each photo's
  /// location is read at most once.
  static Future<String?> of(PhotoGroup group, PhotoSource source) => _byGroup[group] ??= () async {
    for (final p in group.photos) {
      if (!p.hasGps && _noGps.add(p.id)) await source.loadLocation(p);
      if (p.hasGps) return (await instance).near(p.lat!, p.lon!);
    }
    return null;
  }();
}
