#!/bin/bash
set -o pipefail

# Konfigurasi direktori proyek
PROJECT_DIR="/home/nia-devops/wsoj-mini-project"
SCRIPTS_DIR="$PROJECT_DIR/scripts"
DATA_DIR="$PROJECT_DIR/data"
ARCHIVE_DIR="$SCRIPTS_DIR/tar/gz"

# Format tanggal + jam & menit (YYYY-MM-DD_HH-MM)
TS_DIR=$(date "+%Y-%m-%d_%H-%M")
RAW_BASE="$DATA_DIR/raw"
CLEAN_BASE="$DATA_DIR/clean"
RAW_DIR="$RAW_BASE/$TS_DIR"
CLEAN_DIR="$CLEAN_BASE/$TS_DIR"

# Konfigurasi API & Log
URL="https://api.coingecko.com/api/v3/coins/markets?vs_currency=idr&order=market_cap_desc&per_page=10&page=1"
API_KEY="CG-FkKbnTko6pXMLqUmG7rznzYg"
LOG_FILE="/var/log/pipeline.log"
NGINX_LOG="/var/log/nginx/access.log"

# File output (data mentah JSON, data bersih CSV, dan ringkasan statistik)
RAW_DATA="$RAW_DIR/coins_raw.json"
OUTPUT_CSV="$CLEAN_DIR/coins_clean.csv"
SUMMARY_TXT="$CLEAN_DIR/summary.txt"

# Pastikan direktori dasar tersedia
mkdir -p "$RAW_BASE" "$CLEAN_BASE" "$ARCHIVE_DIR"

# Fungsi pencatat log
write_log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" >> "$LOG_FILE"
}

write_log "INFO: Memulai pipeline CoinGecko ($TS_DIR)..."

# 1. Cek konektivitas internet
if ! ping -c 1 -W 3 8.8.8.8 > /dev/null 2>&1; then
    write_log "ERROR: Jaringan tidak ada / Tidak terhubung dengan internet."
    exit 1
fi
write_log "SUCCESS: Koneksi internet terhubung."

# 2. Ambil akses log terakhir dari Nginx
if [ -r "$NGINX_LOG" ]; then
    LAST_NGINX=$(tail -n 1 "$NGINX_LOG")
    if [ -n "$LAST_NGINX" ]; then
        write_log "INFO: Nginx last access -> $LAST_NGINX"
    else
        write_log "INFO: File $NGINX_LOG masih kosong."
    fi
else
    write_log "WARNING: File $NGINX_LOG tidak ditemukan atau tidak punya izin baca."
fi

# 3. Backup folder data lama (menit sebelumnya) ke .tar.gz di scripts/tar/gz/
for TYPE in raw clean; do
    BASE_PATH="$DATA_DIR/$TYPE"
    for OLD_DIR in "$BASE_PATH"/*; do
        [ -d "$OLD_DIR" ] || continue
        DIR_NAME=$(basename "$OLD_DIR")
        if [ "$DIR_NAME" != "$TS_DIR" ]; then
            ARCHIVE_FILE="$ARCHIVE_DIR/${TYPE}_${DIR_NAME}.tar.gz"
            if tar -czf "$ARCHIVE_FILE" -C "$BASE_PATH" "$DIR_NAME" 2>> "$LOG_FILE"; then
                rm -rf "$OLD_DIR"
                write_log "SUCCESS: Folder lama $TYPE/$DIR_NAME di-backup ke $ARCHIVE_FILE"
            else
                write_log "ERROR: Gagal mem-backup $TYPE/$DIR_NAME"
            fi
        fi
    done
done

# Buat folder untuk menit saat ini
mkdir -p "$RAW_DIR" "$CLEAN_DIR"

# 4. Ambil data mentah terbaru dari API CoinGecko
if curl -fsS "$URL" -H "x-cg-demo-api-key: $API_KEY" -o "$RAW_DATA" 2>> "$LOG_FILE"; then
    write_log "SUCCESS: Data mentah tersimpan di $RAW_DATA"
else
    write_log "ERROR: Gagal mengambil data dari API CoinGecko."
    exit 1
fi

# 5. Cleaning data mentah menjadi CSV bersih saja
if tr '{' '\n' < "$RAW_DATA" \
    | grep '"id":' \
    | sed -E 's/.*"id":"([^"]+)".*"symbol":"([^"]+)".*"name":"([^"]+)".*"current_price":([0-9.]+).*"market_cap":([0-9.]+).*/\1,\2,\3,\4,\5/' \
    | awk 'BEGIN {print "id,symbol,name,current_price_idr,market_cap_idr"} {print $0}' \
    > "$OUTPUT_CSV" 2>> "$LOG_FILE"; then
    write_log "SUCCESS: Data CSV bersih tersimpan di $OUTPUT_CSV"
else
    write_log "ERROR: Gagal saat proses cleaning ke CSV."
    exit 1
fi

# 6. Buat ringkasan statistik sederhana dari CSV bersih
if awk -F',' '
NR==2 { min=$4; max=$4; min_name=$3; max_name=$3 }
NR>1 {
    sum+=$4; count++;
    if ($4 > max) { max=$4; max_name=$3 }
    if ($4 < min) { min=$4; min_name=$3 }
}
END {
    printf "=== RINGKASAN STATISTIK CRYPTO (IDR) ===\n"
    printf "Waktu           : %s\n", ts
    printf "Jumlah Koin     : %d\n", count
    printf "Harga Tertinggi : %s (Rp %.0f)\n", max_name, max
    printf "Harga Terendah  : %s (Rp %.0f)\n", min_name, min
    printf "Rata-rata Harga : Rp %.0f\n", (count > 0 ? sum/count : 0)
}' ts="$TS_DIR" "$OUTPUT_CSV" > "$SUMMARY_TXT" 2>> "$LOG_FILE"; then
    write_log "SUCCESS: Ringkasan statistik tersimpan di $SUMMARY_TXT"
else
    write_log "ERROR: Gagal membuat ringkasan statistik."
fi

write_log "INFO: Pipeline selesai dijalankan."
