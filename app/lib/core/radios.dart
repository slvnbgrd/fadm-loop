/// Moods (home prompt: see strings.dart) and their predefined radios.
class RadioStation {
  final String name;
  final String url;
  const RadioStation(this.name, this.url);

  Map<String, String> toJson() => {'name': name, 'url': url};
  factory RadioStation.fromJson(Map<String, dynamic> j) =>
      RadioStation(j['name'] as String? ?? '', j['url'] as String? ?? '');
}

class Mood {
  final String id;
  final String label;
  final String emoji;
  final List<RadioStation> radios;
  const Mood(this.id, this.label, this.emoji, this.radios);
}

/// Maximum number of extra radios a user can add per mood (Settings page).
const int maxExtraRadiosPerMood = 10;

const List<Mood> moods = [
  // Radios from the original script come first in each list.
  Mood('jazz', 'Jazz', '🎷', [
    RadioStation('FIP Jazz', 'https://icecast.radiofrance.fr/fipjazz-midfi.mp3'),
    RadioStation('FIP Groove', 'https://icecast.radiofrance.fr/fipgroove-midfi.mp3'),
    RadioStation('SomaFM Sonic Universe', 'https://ice1.somafm.com/sonicuniverse-128-mp3'),
    // Former "Smooth Jazz" style, merged here in 1.4.0.
    RadioStation('1.FM Bay Smooth Jazz', 'https://strm112.1.fm/smoothjazz_mobile_mp3'),
    RadioStation('101 Smooth Jazz', 'https://101smoothjazz.cdnstream1.com/b22139_128mp3'),
    RadioStation('Smooth Jazz 24/7', 'https://ais-edge89-dal02.cdnstream.com/b75154_128mp3'),
  ]),
  Mood('classical', 'Classical', '🎻', [
    RadioStation('France Musique Classique Plus',
        'https://icecast.radiofrance.fr/francemusiqueclassiqueplus-midfi.mp3'),
    RadioStation('France Musique Baroque',
        'https://icecast.radiofrance.fr/francemusiquebaroque-midfi.mp3'),
    RadioStation('Your Classical Relax', 'https://relax.stream.publicradio.org/relax.mp3'),
  ]),
  Mood('80s', '80s', '📼', [
    RadioStation('Back to the 80s', 'https://mml1.prostream.se/listen/back_to_the_80s/radio.mp3'),
    RadioStation('SomaFM Underground 80s', 'https://ice1.somafm.com/u80s-128-mp3'),
    RadioStation('Heart 80s', 'https://media-ssl.musicradio.com/Heart80sMP3'),
  ]),
  Mood('drone', 'Drone', '🌌', [
    RadioStation('SomaFM Drone Zone', 'https://ice2.somafm.com/dronezone-128-mp3'),
    RadioStation('SomaFM Drone Zone 2', 'https://ice4.somafm.com/dz2-128-aac'),
    RadioStation('SomaFM Deep Space One', 'https://ice2.somafm.com/deepspaceone-128-mp3'),
  ]),
  Mood('goa', 'Trance Goa', '🌀', [
    RadioStation('Party Vibe Goa Trance', 'https://www.partyvibe.com:8062/'),
    RadioStation('Party Vibe Psytrance', 'http://94.130.242.5:8010/stream'),
    RadioStation('Goanight (laut.fm)', 'https://goanight.stream.laut.fm/goanight'),
  ]),
  Mood('minimal', 'Minimal', '⚙️', [
    RadioStation('Minimal Mix Radio',
        'https://minimalmix.radioca.st/media?type=http&nocache=1648820836037'),
    RadioStation('Technolovers Minimal', 'https://stream.technolovers.fm/minimal'),
    RadioStation('Record Minimal', 'https://radiorecord.hostingradio.ru/mini96.aacp'),
  ]),
  Mood('eclectic', 'Eclectic', '🎲', [
    RadioStation('FIP', 'https://icecast.radiofrance.fr/fip-midfi.mp3'),
    RadioStation('Jet FM (Nantes)', 'https://diffusion.lafrap.fr/jetfm.mp3'),
    RadioStation('FIP World', 'https://icecast.radiofrance.fr/fipworld-midfi.mp3'),
  ]),
];

/// "From the files": the user's own music folders / M3U playlists
/// (configured in Settings), not radios.
const Mood localMood = Mood('local', 'From the files', '📂', []);

/// Styles shown on the home screen: radio moods, then the local-music style.
const String micMoodId = 'mic';

/// "From the mic": live recording from the chosen input (Settings), not a radio.
const Mood micMood = Mood(micMoodId, 'From the mic', '🎙️', []);

const List<Mood> allMoods = [...moods, localMood, micMood];

/// Mood ids renamed or merged in 1.4.0 (settings saved by older versions).
const Map<String, String> legacyMoodIds = {'jazzy': 'jazz', 'smoothjazz': 'jazz'};

Mood moodById(String id) {
  final real = legacyMoodIds[id] ?? id;
  return allMoods.firstWhere((m) => m.id == real, orElse: () => allMoods.first);
}
