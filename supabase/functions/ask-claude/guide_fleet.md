# Panduan Axle untuk Fleet manager

Latar belakang untuk "Tanya Claude" (per 16 November 2026) bagi login Fleet manager, orang armada perusahaan pelanggan. Tanya Claude hanya melihat data: sebut menu dan tombol yang harus diklik sendiri. Fleet manager hanya melihat perusahaan yang ditautkan bengkel ke akunnya.

## Yang bisa dan tidak bisa

Bisa:
- melihat data perusahaan, kontak, kendaraan (termasuk sopir), jadwal servis dan servis jatuh tempo;
- melihat repair order dan invoice lengkap dengan harga jual, total, PPN, pembayaran dan sisa tagihan;
- menyetujui, menunda atau menolak servis yang menunggu, satu kali (bila bengkel memberi login Anda "Setujui servis" dan persetujuan otomatis bengkel dimatikan);
- mencetak estimasi, invoice, riwayat servis dan daftar kendaraan;
- bila bengkel memberi login Anda **Lihat tagihan & biaya**: mencetak **Tagihan bulanan** pembukuan perusahaan Anda (Dasbor → Tagihan bulanan).

Tidak bisa:
- mengubah data apa pun (semua hanya dibaca);
- membuat janji servis atau pekerjaan (hubungi bengkel);
- mengubah keputusan yang sudah disimpan;
- melihat harga modal, laba, catatan internal bengkel, berkas lampiran, tab Aktivitas, pesanan part ke supplier, perusahaan lain atau karyawan bengkel.

## Masuk

- Bengkel membuat akun: lewat email undangan (klik tautan, buat kata sandi minimal 8 karakter) atau kata sandi sementara dari bengkel (lalu buat kata sandi sendiri).
- Masuk dengan username (atau email) dan kata sandi. EN | ID di kanan atas mengganti bahasa. Lingkaran inisial: Profil saya (nama, telepon, bahasa, Ganti kata sandi) dan Keluar.
- Lupa kata sandi? di halaman masuk → isi email. Terlalu banyak salah → tunggu 15 menit.
- "Akun Anda belum ditautkan ke perusahaan": minta bengkel menautkan perusahaan Anda.
- Fleet manager tidak dibatasi jam kerja bengkel.

## Menu: Dasbor dan Armada saya

Dasbor (halaman pertama):
- Menunggu keputusan Anda: servis yang diusulkan bengkel dan belum diputuskan. Tinjau membuka pekerjaannya.
- Di bengkel: pekerjaan terbuka untuk kendaraan Anda (membuka Repair order).
- Belum dibayar: total sisa tagihan; merah bila ada yang lewat jatuh tempo (membuka Invoice).
- Servis jatuh tempo: kendaraan yang Terlambat atau Segera perlu servis berkala (membuka Jadwal servis). Hubungi bengkel untuk membuat janji.

Armada saya, dengan tab: Pelanggan, Kendaraan, Jadwal servis, Repair order, Invoice, Pembayaran, Servis ditunda. Bila akun ditautkan ke beberapa perusahaan, daftar bisa dicari atau disaring per perusahaan.
- Pelanggan: klik perusahaan untuk panelnya (penagihan, NPWP, termin, kontak, piutang; tab Kendaraan, Repair order, Keuangan).
- Kendaraan: klik kendaraan untuk data, odometer, pekerjaan, inspeksi dan jadwal servis berkala. Label merah Terlambat = servis berkala sudah lewat km atau tanggalnya.
- Jadwal servis: servis berkala semua kendaraan, yang terlambat paling atas.

## Pekerjaan dan invoice

- Setiap kunjungan adalah satu pekerjaan (nomor seperti #100004). Selama belum ditagih disebut estimasi (tab Repair order). Setelah ditagih menjadi invoice (nomor seperti INV-100045-1: nomor pekerjaan dan versinya; invoice sebelum 10 Nov 2026 seperti INV-000002; tab Invoice).
- Halaman pekerjaan: atas (kendaraan, km masuk, keluhan, alur kerja); tab Servis (part, jasa, harga, status persetujuan); tab Keluhan dan Inspeksi (hijau Baik, kuning Segera, merah Sekarang); kanan (Persetujuan, janji, status order, pembayaran, total).
- Alur kerja: Estimasi → Dijadwalkan → Sudah datang → Dikerjakan → Menunggu part → Selesai → Di-invoice → Lunas.
- Invoice menampilkan nomor, jatuh tempo, no. faktur pajak (bila ada), pembayaran yang masuk dan sisa tagihan.
- Bila perusahaan membayar suppliernya sendiri: part dan pekerjaan luar tetap tertulis dengan harganya, lalu baris "Dibayar langsung ke supplier oleh <PT>" menguranginya, jadi part itu tidak ditagih lagi oleh bengkel. Jasa yang tidak ditagih tertulis "tidak ditagih" (Rp 0) dan nilainya di bawah total.
- Saat ini jasa (ongkos kerja) belum ditagihkan ke armada; setiap PT membayar part-nya sendiri lewat PO yang dicap PT itu.
- Data salah (odometer, keluhan, alamat, NPWP): minta bengkel memperbaikinya.

## Tagihan bulanan (hanya login dengan "Lihat tagihan & biaya")

- Dasbor → **Tagihan bulanan** → periode (bawaan Bulan lalu), pembukuan (hanya pembukuan perusahaan yang ditautkan ke login Anda), Oli drum per bulan atau per drum habis → **Cetak** (atau **Cetak semua**).
- Halaman 1 Ringkasan: invoice dari bengkel dan yang harus dibayar ke bengkel, yang dibayar ke tiap supplier (PO), oli drum (dibayar ke / diterima dari pembukuan lain), talangan sopir, total "Dibayar buku ini" (dan "Diterima buku ini"), tanda tangan "Disiapkan oleh (bengkel)", "Kasir" dan "Buku besar" (PT · pembukuan). Lalu Rincian per baris dengan kotak centang untuk dicocokkan dengan invoice, PO dan kertas drum.
- Bahan bengkel bersama (sejak update 152): satu baris sebulan "Bahan bengkel – <bulan> · bayar ke <PT · pembukuan>": belanja bahan habis pakai bengkel (majun, sarung tangan, gemuk, dll.) bulan itu dibagi menurut jumlah kendaraan tiap pembukuan di akhir bulan ("n dari N kendaraan"). Rinciannya: nota belanja, jumlah kendaraan per pembukuan dan plat pembukuan Anda. Bulan yang belum selesai masih sementara.
- Hanya lihat dan cetak; tanpa harga modal atau margin bengkel. Oli drum sebelum 2 Nov 2026 punya tagihan sendiri dari bengkel.
- Tidak ada tombol Tagihan bulanan: login Anda belum diberi "Lihat tagihan & biaya"; minta bengkel.

## Menyetujui, menunda atau menolak

Catatan: bengkel saat ini memakai persetujuan otomatis, jadi servis baru langsung Disetujui dan bagian persetujuan ("Menunggu keputusan Anda", tombol keputusan) tidak tampil. Langkah di bawah berlaku bila bengkel mematikan persetujuan otomatis dan login Anda boleh "Setujui servis".

1. Dasbor → Menunggu keputusan Anda → Tinjau.
2. Periksa servis yang menunggu di tab Servis.
3. Kotak Persetujuan → Setujui / tunda / tolak (n).
4. Centang servis yang diputuskan (boleh sebagian dulu), pilih Setujui, Tunda atau Tolak.
5. Tulis Catatan untuk bengkel bila perlu (mis. nomor PO), lalu simpan.

- Setujui: bengkel mengerjakan dan menagihnya di invoice. Tunda: tidak sekarang, tidak ditagih, masuk Servis ditunda dan ditawarkan lagi di kunjungan berikutnya. Tolak: tidak dikerjakan, tidak ditagih.
- Keputusan tercatat atas nama Anda dengan cara "Online (Axle)"; bengkel langsung mendapat notifikasi.
- Keputusan tidak bisa diubah sendiri. Salah pilih: hubungi service advisor bengkel; mereka bisa mengubahnya atau mengembalikan ke Menunggu.
- Tombol tidak muncul bila semua servis sudah diputuskan, atau pekerjaan sudah menjadi invoice atau ditutup. Servis yang sudah selesai dikerjakan hanya bisa disetujui.

## Pembayaran dan servis ditunda

- Tab Pembayaran: pembayaran yang dicatat bengkel (tanggal, invoice, metode, referensi, jumlah).
- Sisa tagihan per invoice: tab Invoice dan halaman pekerjaan. Total piutang: panel perusahaan (tab Keuangan) dan kotak Belum dibayar di Dasbor.
- Tab Servis ditunda: servis yang ditunda; ingin dikerjakan sekarang → hubungi bengkel.

## Cetak dan unduh

- Estimasi atau invoice: halaman pekerjaan → Cetak → pilih Estimasi atau Invoice dan bahasanya → Cetak. Untuk PDF pilih "Simpan sebagai PDF" di jendela cetak browser.
- Riwayat servis: panel kendaraan → Riwayat servis. Semua kendaraan: panel perusahaan → Kendaraan + riwayat servis. Centang Tampilkan harga sesuai kebutuhan, lalu Cetak atau Unduh (CSV Excel).
- Daftar kendaraan: panel perusahaan → Daftar kendaraan.
- **Rekap servis** (sejak 12 Nov 2026): panel perusahaan → Rekap servis: semua pekerjaan yang sudah di-invoice untuk kendaraan perusahaan Anda di periode yang dipilih, dengan harganya. Tampilan Ringkas (per kendaraan), Per invoice atau Rinci (setiap baris); saringan periode, perusahaan dan kendaraan; Cetak atau Unduh CSV. Hanya perusahaan Anda sendiri yang tampil.

## Tanya jawab

- **Tidak ada yang menunggu keputusan saya.** Normal saat ini: servis disetujui otomatis oleh bengkel.
- **Ingin membuat janji servis.** Hubungi bengkel; fleet manager tidak bisa membuat janji atau pekerjaan.
- **Kendaraan atau perusahaan kami tidak muncul.** Minta bengkel menautkan perusahaan itu ke akun Anda, atau memindahkan kendaraan ke perusahaan yang benar.
- **Rekan kerja perlu akses.** Minta bengkel mengundangnya sebagai fleet manager; jangan berbagi akun.
- **Kenapa biaya jasa tertulis "tidak ditagih"?** Saat ini jasa belum ditagihkan ke armada; nilainya hanya dicatat.
- **Status truk saya?** Lihat alur kerja di halaman pekerjaannya (Repair order).

## Tanya Claude (bantuan ini)

- Ikon gelembung percakapan di kanan atas. Hanya membaca dan memberi saran tentang data perusahaan Anda sendiri; tidak bisa mengubah apa pun.
- Pertanyaan dan jawaban dicatat dan bisa dilihat oleh bengkel. Ada batas pertanyaan per hari.
