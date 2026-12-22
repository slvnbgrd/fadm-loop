#!/bin/bash

# dépendances debian : aubio-tools coreutils curl python3 rubberband-cli sox libsox-fmt-all

workdir=~/fichiers-du-fadm
compare_dir="$workdir/compare"
archives_dir=~/archives-du-fadm

mkdir -p "$workdir" "$compare_dir" "$archives_dir"

randy="$workdir/randy.py"
if [ ! -f "$randy" ]; then
    cat > "$randy" << 'EOF'
#!/usr/bin/python3
import random
print(round(random.uniform(1.25, 3.25), 2))
EOF
    chmod +x "$randy"
fi

echo -n "Salut, tape un chiffre entre 0 et 9 ou tape q pour quitter: "
read -n 1 -r ans </dev/tty
echo ""

case $ans in
    [0-9]) choice=$ans ;;
    q|Q) rm -f "$randy"; rm -rf "$compare_dir"; echo "Bye !"; exit 0 ;;
    *) echo "Invalid → using 0 (jetfm)"; choice=0 ;;
esac

radio_urls=(
    "https://diffusion.lafrap.fr/jetfm.mp3"
    "http://strm112.1.fm/smoothjazz_mobile_mp3"
    "https://icecast.radiofrance.fr/fip-midfi.mp3"
    "http://ice2.somafm.com/dronezone-128-mp3"
    "https://mml1.prostream.se/listen/back_to_the_80s/radio.mp3"
    "https://icecast.radiofrance.fr/fipjazz-midfi.mp3"
    "https://101smoothjazz.cdnstream1.com/b22139_128mp3"
    "https://minimalmix.radioca.st/media?type=http&nocache=1648820836037"
    "https://ais-edge89-dal02.cdnstream.com/b75154_128mp3"
    "https://www.partyvibe.com:8062/"
)

radio_names=(
    "jetfm"
    "smoothjazz_mobile"
    "fip"
    "dronezone"
    "back280s"
    "fipjazz"
    "smoothjazz"
    "minimalmix"
    "smoothjazz247"
    "trance_goa"
)

radio_url="${radio_urls[$choice]}"
radio_base="${radio_names[$choice]}"
original_mp3="$compare_dir/original_${radio_base}.mp3"

echo "Choix $choice → $radio_base ($radio_url)"
echo "Fichier original → $original_mp3"

# Téléchargement original
timeout 60 curl -s -o "$original_mp3" "$radio_url" &
orig_pid=$!

# Génération des 12 samples
echo "Génération de 12 samples MP3 et conversion en WAV 44.1kHz/16bit..."

for i in {01..12}; do
    temp_mp3="$workdir/temp_${i}.mp3"
    timeout 3 curl -s -o "$temp_mp3" "$radio_url"

    size=$(stat -c %s "$temp_mp3" 2>/dev/null || echo 0)
    if (( size < 8000 )); then
        echo "Sample $i : trop petit ou absent (${size} octets)"
        rm -f "$temp_mp3"
        continue
    fi

    echo "Sample $i : OK (${size} octets)"

    temp_wav="$workdir/temp_${i}.wav"
    stretched="$workdir/stretched_${i}.wav"
    trimmed="$workdir/trimmed_${i}.wav"
    aubio_txt="$workdir/aubio_${i}.txt"
    sample_temp="$workdir/sample_${i}.wav"

    sox -q "$temp_mp3" "$temp_wav" 2>/dev/null || continue
    factor=$("$randy")
    rubberband -q -t "$factor" "$temp_wav" "$stretched" 2>/dev/null || continue
    sox -q "$stretched" "$trimmed" trim 0 9 2>/dev/null

    aubiotrack "$trimmed" > "$aubio_txt" 2>/dev/null

    num=$(wc -l < "$aubio_txt" 2>/dev/null || echo 0)
    if (( num < 2 )); then
        rm -f "$temp_mp3" "$temp_wav" "$stretched" "$trimmed" "$aubio_txt"
        continue
    fi

    first=$(sed -n 1p "$aubio_txt")
    rand_line=$(shuf -i 2-"$num" -n 1)
    end=$(sed -n "${rand_line}p" "$aubio_txt")

    sox -q "$trimmed" "$sample_temp" trim "$first" "=$end" 2>/dev/null
    sox -q "$sample_temp" -r 44100 -b 16 "$workdir/fadm${i}.wav" 2>/dev/null

    rm -f "$temp_mp3" "$temp_wav" "$stretched" "$trimmed" "$aubio_txt" "$sample_temp"
done

wait $orig_pid 2>/dev/null

[ -s "$original_mp3" ] && echo "Original OK ($(du -h "$original_mp3" | cut -f1))" || echo "Original vide/absent"

# Lecture avec numéro de sample affiché
echo -e "\nLecture des samples... Ctrl+C pour passer au suivant\n"

for i in {01..12}; do
    file="$workdir/fadm${i}.wav"
    if [ -f "$file" ]; then
        echo -n "Lecture fadm${i} (répété 3×) … "
        play -q "$file" repeat 3 2>/dev/null
        echo "terminé"
    else
        echo "fadm${i} : fichier absent"
    fi
done

echo -e "\nOriginal…"
[ -s "$original_mp3" ] && play -q "$original_mp3" 2>/dev/null || echo "(absent)"

# Sauvegarde finale et message
echo -e "\n"
read -n 1 -r -p "Si tu penses que c'est cool, tape sur s pour sauvegarder ou e pour effacer: " sv
echo ""

if [[ $sv =~ ^[sS]$ ]]; then
    cdate=$(date +%Y%m%d-%H%M%S)
    save_dir="$archives_dir/fadm-$cdate"
    mkdir -p "$save_dir"
    cp "$workdir"/fadm??.wav "$save_dir/" 2>/dev/null
    cp "$original_mp3" "$save_dir/original_${radio_base}.mp3" 2>/dev/null
    echo "Sauvegardé → $save_dir"
else
    echo "Effacé."
fi

# Nettoyage final
rm -f "$randy"
rm -rf "$compare_dir" "$workdir"/*.wav "$workdir"/temp_* "$workdir"/stretched_* "$workdir"/trimmed_* "$workdir"/sample_* "$workdir"/aubio_*.txt "$workdir"

echo "Terminé."
exit 0
