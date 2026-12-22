// User-visible strings that are likely to be tweaked.

/// Prompt shown at the top of the home screen (one constant, easy to change).
const String homePrompt = "What's feeding the tape today?";

/// Status shown while capturing a take, for every source (radio, files, mic).
const String recordingSourceStep = 'Recording the source…';

/// Lead-in before the first microphone take.
const String micGetReadyStep = 'Get ready…';

/// Default input label on Android when none is chosen in Settings.
const String androidDefaultInputLabel = 'Built-in microphone';

/// Default input label on Linux when none is chosen in Settings.
const String linuxDefaultInputLabel = 'System default';

/// Processing screen headline while the single microphone recording runs.
const String micRecordingHeadline = 'Your recording';

/// Stop button shown during the microphone recording.
const String micStopLabel = 'Stop recording';

/// Settings: title / help of the recording length choice.
const String micLengthTitle = 'Mic recording length';
const String micLengthHelp =
    '“From the mic” makes one recording of this length, then cuts the samples out of it '
    'at random places, like it does for a radio. You can stop it earlier.';

/// Original (the full recording) wording for "From the mic".
const String micOriginalTitle = 'Original (your recording)';

/// Discreet Settings footer (tappable; opens [fadmMeaningUrl] in the browser).
const String fadmMeaningLabel = 'FADM origins';
const String fadmMeaningUrl =
    'https://store.fatcat.online/release/355693-dorine-muraille-mani';
