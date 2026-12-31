# Panduan Axle untuk staf bengkel

Latar belakang untuk "Tanya Claude", per 16 November 2026 (update 150). Tanya Claude hanya melihat data, tidak mengubah apa pun: sebut menu dan tombol yang harus diklik sendiri oleh pengguna. Nama tombol persis seperti di layar.

## Peran dan hak singkat

| Peran | Ringkasnya |
|---|---|
| Pemilik | Semuanya. Hanya Pemilik yang bisa menghapus kendaraan, perusahaan dan kontak, mengubah harga semua part sekaligus, dan menjadikan orang lain Pemilik. |
| Admin | Sama dengan Pemilik, kecuali hal-hal khusus Pemilik di atas dan mengubah akun Pemilik. |
| Service advisor | Pekerjaan dari janji sampai invoice, pelanggan, kendaraan, katalog, PO, terima part, retur, core, bayar tagihan supplier, semua laporan, harga modal. Tidak mencatat pembayaran pelanggan. |
| Kasir | Pembayaran, uang muka, pengembalian, kredit, tagihan supplier, no. faktur pajak, bukti transfer, 3 laporan uang. Lainnya hanya dilihat; tanpa harga modal katalog; tanpa tombol +. |
| Teknisi | Hanya melihat. Harga hanya di pekerjaan yang punya servis atas namanya (lainnya "—"). Tanpa Laporan dan tombol +. |
| Hanya lihat | Hanya melihat, tanpa harga, pembayaran dan Laporan. |
| Fleet manager | Orang armada pelanggan; menu sendiri (Dasbor, Armada saya). |

Hanya Pemilik dan Admin yang bisa: membatalkan (void) invoice, menghapus estimasi, mengoreksi stok (Sesuaikan stok), menerbitkan kredit baru (Nota kredit), mengubah atau menghapus pembayaran pada invoice yang sudah terbit, mengubah Pengaturan, mengelola pengguna, mengizinkan lembur, impor data.

## Kebijakan bengkel yang perlu diketahui

- Jasa (ongkos kerja) belum ditagihkan ke armada untuk saat ini. Setiap PT membayar part-nya sendiri lewat PO yang dicap PT itu.
- Part sisa (dibeli lewat PO yang dibayar PT tetapi tidak terpakai) tetap dihitung sebagai stok, dan sejak 12 Nov 2026 Axle mencatat milik PT · pembukuan siapa (lihat bagian 6, "Sisa part dari PO"). Secara fisik tetap diberi label PT di rak. Tidak ada fitur "titipan" terpisah.
- Persetujuan pelanggan saat ini otomatis (Pengaturan "Setujui pekerjaan otomatis" menyala): servis baru langsung berstatus Disetujui. Persetujuan diawasi service advisor dan diperiksa lagi oleh pimpinan setelah servis, jadi sejak 16 Nov 2026 (update 150) layar persetujuan disembunyikan selama pengaturan itu menyala (lihat bagian 3). Hanya **Tunda** yang tersisa; servis yang tidak jadi biasanya dihapus saja.
- **Setiap part punya nomor part dan ada di katalog** (sejak 16 Nov 2026): lihat bagian 9a.
- Oli bulk (drum) dicatat dalam liter (satuan "L"). Stok oli bulk boleh minus dengan sengaja; Pemilik memakai angka itu untuk mengukur pemakaian. Jangan menyarankan koreksi stok oli bulk kecuali Pemilik memintanya.
- Jam pakai aplikasi: bila "Batasi staf sesuai jam buka bengkel" menyala, Service advisor, Kasir, Teknisi dan Hanya lihat hanya bisa memakai Axle mulai 1 jam sebelum buka sampai 1 jam setelah tutup (menurut Pengaturan → Jam buka). Di luar itu muncul layar "Di luar jam kerja". Pemilik, Admin dan Fleet manager tidak dibatasi.

## Bagian layar

- Menu atas (sejak update 162, Januari 2027; tujuh menu, tiap menu punya tab sendiri):
  - **Dasbor**: Ringkasan, Hari ini.
  - **Pekerjaan**: Papan kerja, Kalender, Repair order, Invoice, Servis ditunda, Cek km (Cek km untuk yang mengubah pekerjaan).
  - **Armada**: Perusahaan, Kendaraan, Perlu dipanggil (truk yang perlu dipanggil dan jadwal servis yang jatuh tempo).
  - **Part & stok**: Stok, Purchase order, Retur, Core, Drum, Pemasok.
  - **Keuangan**: Buku kas (hanya Pemilik), Tagihan PT, Tagihan supplier, Tagihan bulanan (Pemilik/Admin), Bahan bengkel, Pembayaran, Insentif (Pemilik/Admin), Tutup bulan (Pemilik/Admin). Tiap orang hanya melihat tab yang boleh dibuka; Teknisi dan Hanya lihat tidak punya menu ini.
  - **Laporan**: daftar laporan di samping, dikelompokkan Uang, Bengkel, Stok (hanya untuk Pemilik, Admin, Service advisor, Kasir).
  - **Katalog**: Part, Jasa, Paket servis, Paket harga tetap, Biaya, Diskon, Inspeksi, Data master (Kategori, Nama part, Daftar periksa).
  - Alamat dan tautan lama tetap terbuka di tempat barunya. Fleet manager tetap punya menunya sendiri.
- Kanan atas: kotak cari, tombol + (Pekerjaan baru, Pelanggan baru, Kendaraan baru, Part baru, Janji servis baru, Purchase order baru; sesuai hak peran), roda gigi Pengaturan, lonceng Notifikasi, EN | ID, lingkaran inisial (Profil saya, Keluar).
- Cari: nama perusahaan, plat (spasi bebas), nomor pekerjaan atau invoice, lalu Enter. Plat atau nomor lengkap langsung membuka datanya.
- Lonceng: servis terlambat/segera jatuh tempo, invoice lewat jatuh tempo, keputusan online fleet manager.
- Profil saya: nama, telepon, bahasa, Ganti kata sandi (username hanya diubah admin). Lupa kata sandi? di halaman masuk → isi email. Terlalu banyak salah → tunggu 15 menit.

## 1. Membuat pekerjaan (Pemilik, Admin, Service advisor)

1. + → Pekerjaan baru (atau Pekerjaan baru di panel kendaraan, Jadwal servis, Papan Kerja; atau + Buat estimasi baru di janji).
2. Di kolom Perusahaan ketik nama perusahaan, plat nomor atau nama sopir; memilih kendaraan sekaligus mengisi perusahaannya.
3. Isi Odometer masuk saat truk sudah ada di bengkel. Prioritas (Rendah, Sedang, Tinggi, Mendesak), Service advisor.
4. Sopir: nama dan No. HP sopir ("Dibawa oleh"). Bila kendaraan belum punya sopir, sopir ikut tersimpan di kendaraan; bila beda, centang "Jadikan sopir tetap …" (hilangkan centang untuk sopir pengganti sekali saja).
5. Keluhan pelanggan: satu keluhan per baris.
6. Buat pekerjaan. Bila kendaraan masih punya pekerjaan terbuka, Axle memperingatkan; biasanya lanjutkan pekerjaan yang lama.

Nomor pekerjaan 6 angka (mis. #100004). Pekerjaan tetap berjudul "(Estimasi)" sampai invoice dibuat.

- **Ulangi pekerjaan sebelumnya** (sejak 11 Nov 2026): tab Servis → tombol Ulangi pekerjaan sebelumnya, atau di pekerjaan baru tulisan "Truk ini terakhir servis … — Ulangi?". Pilih servis dari pekerjaan sebelumnya truk itu (atau cari No. pekerjaan), mekanik boleh dipilih → Salin. Harga = harga katalog hari ini, jumlah sama (cek liter oli bulk); keluhan tidak ikut; baris yang dulu di PO jadi baris biasa.
- **Simpan sebagai paket**: menu … servis (juga di pekerjaan yang sudah di-invoice) → Simpan sebagai paket: part dan jasa dari katalog jadi paket servis (Katalog → Paket servis). Part ketik manual tidak ikut. Pemilik, Admin, Service advisor.

## 2. Keluhan → servis (Pemilik, Admin, Service advisor)

- Pengaturan "Keluhan otomatis jadi servis" menyala: setiap baris keluhan langsung menjadi satu servis dengan nama yang sama dan saling terhubung. Bila sudah ada servis dengan nama itu, servis itu yang dihubungkan.
- Di servis yang masih kosong klik Isi dari paket… lalu pilih paket servis (mis. ganti oli + filter). Jadwal servis kendaraan yang cocok ikut terhubung.
- Atau tambah sendiri: Tambah jasa, part, atau biaya dari katalog… (stok di rak terlihat di daftar; part yang cocok untuk kendaraan ini muncul lebih dulu). Barang di luar katalog: + Baris manual… (Jasa, Part, Biaya, Sublet).
- Tambah paket servis atau paket harga tetap… di atas daftar servis menambah servis baru dari paket. Tambah servis = servis kosong.
- "N alternatif" di baris part: Ganti dengan ini atau Tambah. Menu … servis: urutan, Diskon servis…, Jadikan harga tetap, Hapus servis.
- Kolom Status baris part: Ada stok, Stok tinggal n, Stok habis, Diambil dari stok, atau status PO (Dipesan, Di draf PO, n dari m datang, Sudah datang).
- Servis kosong (tanpa part, jasa, atau mekanik) otomatis dihapus saat invoice dibuat; dialog invoice menyebut namanya.
- Pita kuning di atas pekerjaan: jadwal servis yang jatuh tempo (Tambahkan ke pekerjaan) dan servis yang pernah ditunda (Lihat dan tambahkan).
- Servis terakhir (tanggal · km · pekerjaan · invoice) tampil di halaman pekerjaan dan panel kendaraan.
- Inspeksi: tab Inspeksi → Mulai inspeksi → pilih daftar periksa → tiap poin hijau (Baik), kuning (Segera), merah (Sekarang). Jadikan keluhan untuk poin kuning/merah.

## 3. Persetujuan (Pemilik, Admin, Service advisor; Fleet manager untuk perusahaannya)

- Saat ini servis baru otomatis Disetujui. Hanya servis Disetujui yang masuk invoice.
- **Selama "Setujui pekerjaan otomatis" menyala** (sejak 16 Nov 2026): tidak ada kotak Persetujuan, tombol Catat persetujuan, lencana persetujuan, kolom Persetujuan di Papan Kerja, "Boleh menyetujui" di kontak, maupun tombol keputusan untuk fleet manager. Cetakan estimasi menulis "Diterima oleh", bukan "Disetujui oleh". Di setiap servis (yang belum Selesai) ada tombol **Tunda**: servis pindah ke Servis ditunda (tidak ditagih) dan tombolnya berubah jadi **Kembalikan**. Tidak ada Tolak; servis yang tidak jadi dihapus.
- Bila pengaturan itu dimatikan, semua yang di bawah ini muncul lagi. Untuk menolak atau menunda: kotak Persetujuan di kanan → Catat persetujuan → centang servis → Setujui, Tunda, Tolak, atau Kembalikan ke menunggu → isi Lewat (Langsung, Telepon, WhatsApp, Email, Internal) dan Diputuskan oleh → Simpan keputusan.
- Ditunda: tidak ditagih, masuk Pekerjaan → Servis ditunda untuk kunjungan berikutnya (Tambahkan ke pekerjaan… atau Abaikan…). Ditolak: tidak ditagih.
- Servis yang sudah Selesai tidak bisa ditolak atau ditunda; kembalikan status kerjanya dulu.
- Bila persetujuan otomatis dimatikan, servis baru mulai sebagai Menunggu dan fleet manager bisa memutuskan sendiri secara online (tercatat "Online (Axle)", staf mendapat notifikasi). Fleet manager tidak bisa mengubah keputusannya; staf yang mengubah lewat Catat persetujuan.

## 4. Menugaskan mekanik (Pemilik, Admin, Service advisor)

- Per servis: pilih teknisi di kepala servis.
- Sekaligus: Mekanik untuk semua servis di tab Servis (hanya pekerjaan terbuka; servis yang sudah selesai tetap dengan mekaniknya).
- Mekanik wajib ada di setiap servis yang disetujui sebelum invoice.
- Teknisi tidak mengubah apa pun; mereka melapor ke Service advisor (servis selesai, kerusakan lain, part kurang, jam kerja, hasil inspeksi). Tugas teknisi: Papan Kerja (saringan Semua mekanik → namanya) dan Kalender tampilan Hari.

## 5. Status dan alur kerja

Urutan: Estimasi → Dijadwalkan → Sudah datang → Dikerjakan → Menunggu part → Selesai → Di-invoice → Lunas.

Pengaturan "Status pekerjaan bergerak sendiri" menyala. Status hanya bergerak sendiri setelah km masuk diisi:
- km masuk diisi pada pekerjaan Estimasi atau Dijadwalkan → Sudah datang (tidak ada tombol "kendaraan tiba" terpisah);
- mekanik dipasang atau kerja dimulai → Dikerjakan;
- ada part yang dipesan (PO) dan belum datang → Menunggu part; setelah diterima kembali ke Dikerjakan;
- semua servis selesai → Selesai (servis kosong tidak dihitung).

Manual: kotak Alur kerja di halaman pekerjaan, atau seret kartu di Papan Kerja (hanya yang belum di-invoice). Pindah ke Selesai manual menanyakan dulu, lalu servis yang disetujui ikut selesai. "Menunggu part" manual tanpa PO tetap dipertahankan. Di-invoice dan Lunas otomatis. Pindah ke Dijadwalkan tanpa janji membuka form janji.

Status kerja per servis: Belum, Dikerjakan, Selesai (diubah advisor di kepala servis).

## 6. PO dan menerima part (Pemilik, Admin, Service advisor)

Dua jenis PO: PO pekerjaan (nomor seperti 100005-101, dibuat dari pekerjaan) dan PO stok (nomor 900001 dst., untuk mengisi rak).

Memesan untuk pekerjaan: kotak Pesanan part → Pesan part / sublet. Part yang stoknya kurang sudah dicentang, kecuali oli bulk (drum): tidak pernah dicentang otomatis (centang hanya bila memang mau pesan oli). Part yang punya harga jual tapi modalnya 0 diisi modal perkiraan dari harga jual ("modal dari harga jual: periksa"); periksa sebelum membuat PO. Pilih supplier, jumlah, harga beli → Buat dan tandai dipesan (atau Simpan sebagai draf). Status pekerjaan jadi Menunggu part.

Untuk stok: Part & stok → Stok → centang → Pesan yang dipilih, atau + → Purchase order baru → Buat draf → tambah part → Tandai dipesan.

Menerima part yang sudah datang (sejak update 154, Desember 2026, **wajib foto nota supplier**):
1. Buka PO-nya (Part & stok → Purchase order, cari nomor/supplier/plat/part; atau klik PO di "Menunggu apa" atau kotak Pesanan part).
2. Klik Terima part. Di kiri ada **Foto nota (wajib)**: scan **QR** pakai kamera HP (halaman foto di HP tanpa login, berlaku 15 menit, hanya untuk kirim foto, tidak menampilkan harga), atau **pilih file di komputer**. Bisa beberapa halaman. Foto dari HP muncul di komputer dalam beberapa detik ("Foto nota diterima ✓"). Nota yang sama untuk PO lain dari supplier itu: **Sudah difoto untuk PO lain?** lalu pilih notanya.
3. Bila dinyalakan Pemilik, **Claude membaca nota** beberapa detik setelah foto terakhir masuk: No. nota, tanggal dan total terisi, kolom "Di nota" menunjukkan jumlah × harga per baris. Periksa dulu. Bila ada beda (total, harga, jumlah, supplier, no. nota sudah dipakai di PO lain) muncul peringatan; centang **Sudah dicek** untuk tetap menerima (beda itu tercatat). Peringatan tidak pernah memblokir. Tidak terbaca: isi manual.
4. Di Datang sekarang ketik jumlah yang benar-benar datang (Semua datang mengisi semuanya). Sisanya tetap dipesan. Isi Diterima tanggal, No. nota / faktur, Tanggal nota, Total nota; Jatuh tempo bayar boleh dikosongkan (dihitung dari termin).
5. Klik Terima. Part masuk ke rak dan muncul di Tagihan supplier. Part keluar dari rak saat pekerjaan yang memakainya dibuatkan invoice.
- Tanpa foto nota hanya Pemilik/Admin: **Terima tanpa foto (izin Pemilik/Admin)**, tulis alasannya, centang "Kesalahan advisor" bila itu kesalahan advisor (dihitung di insentif). PO itu lalu menampilkan **Nota belum ada** di kotak **Berkas · nota supplier** sampai fotonya ditambah (**Tambah foto nota**).
- Kotak Berkas di halaman PO menunjukkan nota-nota PO itu (foto, nomor, tanggal, jumlah). Akhir bulan: Keuangan → Tagihan PT → **Cocokkan nota**: tiap nota dicentang Cocok atau Beda (dengan catatan) terhadap salinan dari supplier.
- Pemilik dapat mematikan "Foto wajib" di Pengaturan → Insentif staf & foto nota.
- **Nota menyusul** (sejak update 155, Desember 2026; untuk semua yang boleh menerima part): barang sudah datang tetapi nota dari toko belum (mis. toko menyusulkan notanya bulan berikutnya). Di jendela Terima part centang **Nota menyusul**, lalu foto **PO yang dicap/ditandatangani toko atau surat jalan** (wajib, lewat QR atau file). Terima di tanggal barang datang. Kolom no. nota, tanggal nota dan total nota tidak diisi; Claude tidak membaca foto bukti. PO lalu menampilkan **Nota menyusul** di kotak Berkas ("Diterima … oleh …, n hari lalu"; merah **Terlambat** setelah batas hari) sampai nota aslinya ditambahkan dengan **Tambah nota** (foto, no. nota, tanggal, total). Foto bukti tetap tersimpan di Berkas. Dasbor: baris **Nota menyusul** (yang terlama, berapa yang terlambat). Tagihan PT → Cocokkan nota menghitungnya sebagai nota yang belum ada. Nota yang baru ditambahkan setelah batas hari (bawaan 7 hari, Pengaturan → Insentif staf & foto nota → "Nota menyusul: batas hari"), atau belum ada setelah batas itu, dihitung sebagai kesalahan penerimaan itu di insentif ("nota datang n hari kemudian").

Lainnya di PO:
- **Sudah ada di katalog?** (sejak 11 Nov 2026): saat mengetik part di luar katalog di PO atau di pekerjaan, Axle menunjukkan part katalog yang mirip (nama atau nomor part) dengan stoknya; klik **Pakai ini** supaya yang dipakai part katalog. Baris pekerjaan yang sudah di PO dihubungkan lewat Katalog → Part di luar katalog.
- **PPN dihitung sekali dari total PO** (dan per invoice supplier bila PO datang bertahap), sama seperti faktur supplier, jadi tidak ada selisih Rp 1. Di PO, jumlah per baris tampil sebelum PPN.
- **Dibayar sopir dulu (talangan)**: bila sopir membayar sendiri ke bengkel luar atau toko, di PO bagian "Yang membayar supplier" centang Dibayar sopir dulu (talangan); nama dan HP sopir terisi dari pekerjaan, isi No. nota. Sopir diganti oleh PT · pembukuan perusahaan truknya (atau oleh bengkel bila perusahaannya membayar ke bengkel). Penggantian uang sopir disetujui pimpinan langsung (lisan atau WhatsApp), jadi sejak 12 Nov 2026 Axle tidak mencatat status Belum/Sudah diganti dan tidak ada tombol Sudah diganti. Cetakan PO dan cetakan invoice/estimasi menandai PO ini: baris part "Dibayar sopir dulu: <nama>" dan kotak **Dibayar sopir dulu (talangan)** dengan PO, nota, jumlah dan siapa yang mengganti. Lembar "bukti penggantian" tidak dipakai lagi. Bengkel tidak membayar supplier untuk PO ini.
- Salah jumlah diterima: menu baris → Koreksi jumlah diterima. Menu …: Cetak PO, Batalkan PO / Batalkan yang belum datang, Hapus draf.
- Harga modal dari PO otomatis masuk ke baris part di pekerjaan. Harga jual ikut (= modal × markup bawaan, saat ini 0%) selama belum diketik sendiri; harga jual yang diketik di pekerjaan tidak ditimpa.
- Baris pekerjaan dan baris PO-nya saling terhubung:
  - Nama diganti di salah satu, yang lain ikut. Invoice yang sudah terbit tidak berubah.
  - Harga modal: baris pekerjaan dan baris PO-nya memakai satu harga modal. Yang terakhir diubah (di pekerjaan atau di PO) yang berlaku, selama baris PO belum dibayar dan tidak dibatalkan dan pekerjaan belum di-invoice. Jadi boleh pesan dengan harga Rp 0 dulu bila harganya belum tahu.
  - Jumlah ikut berubah di kedua tempat hanya selama PO masih Draf. Setelah dipesan, pekerjaan menampilkan "PO …: dipesan 4 · pekerjaan butuh 6"; ubah jumlah di PO bila supplier setuju.
  - Bila harga modal di PO tetap berbeda (baris PO sudah dibayar), di bawah baris pekerjaan tertulis "Harga di PO …: Rp …".
- Baris yang ditambahkan langsung di PO pekerjaan (belum ada di pekerjaan) ditandai "Belum ada di pekerjaan #…". Klik **Masukkan ke pekerjaan** di PO, atau di kotak Pesanan part di halaman pekerjaan: pilih servisnya (atau servis baru "Part tambahan"). Baris yang sama dengan baris yang sudah ada di pekerjaan dihubungkan, bukan ditambah dua kali.
- Pekerjaan luar (sublet), mis. bubut, pasang/balancing ban oleh toko ban:
  - Tambahkan baris jenis Sublet di servis, lalu **Pesan part / sublet**.
  - Pekerjaan luar boleh ke supplier mana pun, jadi toko ban yang menjual ban sekaligus memasangnya cukup satu PO (ban = part, pasang = sublet). Part hanya ke pemasok part; bengkel sublet hanya menerima pekerjaan luar dan hanya untuk PO pekerjaan.
  - Di PO dan cetakannya tertulis "pekerjaan luar". Saat selesai, **Terima** dengan no. invoice mereka: stok tidak berubah, harganya masuk ke baris sublet, tagihannya masuk Tagihan supplier (atau Tagihan PT bila PO-nya dibayar PT).
  - Pekerjaan luar tidak bisa diretur. Di invoice tetap tertulis sebagai Sublet.
  - Selama belum selesai, "Menunggu apa" menulis "Sublet: … · PO … · supplier", status pekerjaan Menunggu part.
- Cetak PO pekerjaan memuat kotak Kendaraan (plat, Sopir, "Pemilik: <PT pemilik truk>") agar supplier tahu PT mana yang membayar.
- Tulisan "N di rak" di baris PO adalah jumlah fisik di rak. Angka itu bisa termasuk part yang sudah dipakai di pekerjaan lain yang belum di-invoice, jadi yang benar-benar tersedia bisa lebih kecil, bahkan minus. Cek Tersedia di Part & stok → Stok atau di Kartu stok.
- "{n} tidak dipakai di job … · ada di stok": part datang untuk pekerjaan tetapi tidak jadi dipakai, sekarang dihitung sebagai stok. Secara fisik beri label PT pemiliknya.
- **Sisa part dari PO** (sejak 12 Nov 2026): setelah pekerjaannya di-invoice, sisa part dari PO yang dibayar PT menjadi milik PT · pembukuan itu. PO (layar dan cetakan) menulis "… tidak dipakai di job #… · ada di stok · disimpan untuk <PT · pembukuan>" dan nanti "1 dipakai di job #… · INV-…". Pekerjaan lain yang mengambil part itu dari stok otomatis memakai sisa milik pembukuannya sendiri dulu (yang paling lama); di baris pekerjaan tertulis "Akan diambil dari sisa PO … · job #… · INV-…" dan setelah invoice "Diambil dari sisa PO …" (juga di cetakan invoice). Bila yang ada di rak hanya sisa milik pembukuan lain, tertulis "Di rak hanya ada sisa milik …" dan invoice ditolak: pesan part sendiri untuk pekerjaan itu, atau Pemilik/Admin membuat invoice dengan alasan (tercatat di invoice dan Aktivitas). Invoice yang dibatalkan mengembalikan sisanya. Oli bulk tetap memakai aturan drum. Sisa lama yang sudah ada di rak ikut tercatat.
- Part yang diketik manual tidak dihitung di stok. Tambah ke katalog di baris PO/pekerjaan, atau Katalog → Part → Part di luar katalog (Part katalog baru / Hubungkan ke part di katalog). Baris pekerjaan dan baris PO-nya ditambahkan bersama. Memasukkan hitungan ke stok hanya Pemilik/Admin; lainnya pilih "Mulai dari 0".
- **Nomor part lain** (sejak 11 Nov 2026): di form part, baris Merek + No. part dengan tombol **+ Tambah nomor** (nomor merek lain atau nomor pengganti untuk part yang sama; satu harga, satu stok). Merek yang distok dan diberi harga sendiri tetap part sendiri. Bila nomor yang diketik sudah ada di part lain, muncul "Nomor ini sudah ada di: …"; cek dulu sebelum membuat part baru.

## 7. Retur dan core (Pemilik, Admin, Service advisor)

- Retur part yang sudah diterima: buka PO → Retur ke supplier → isi jumlah Dikembalikan → Tandai untuk retur.
- Retur dari rak: Part & stok → Retur → Retur dari stok.
- Langkah retur: Akan dikirim → Dikirim (stok keluar dari rak saat ini) → Diterima supplier → Direfund (isi No. nota kredit).
- Core (mis. aki lama): muncul di Part & stok → Core saat pekerjaan dengan part bercore di-invoice. Tandai Sudah dilepas, lalu ikuti sampai Direfund.

## 8. Stok dan kartu stok

- Part & stok → Stok: Di rak, Di estimasi, Tersedia (= di rak dikurangi kebutuhan estimasi terbuka), Dipesan. Habis, Menipis, Perlu dipesan muncul sendiri (dari Pesan ulang di).
- Kartu stok: Part & stok → Stok → klik nama part (atau Kartu stok di part katalog). Menampilkan Stok sekarang (dengan satuan, mis. L), Terpakai hari ini, 7 hari terakhir (jumlah pekerjaan dan rata-rata), Di estimasi terbuka, Dipesan, dan Riwayat (Semua, Keluar, Masuk, Penyesuaian) dengan nomor pekerjaan/invoice/PO, kendaraan, siapa, dan saldo setiap baris. "di bawah nol" berarti terpakai lebih banyak dari yang masuk.
- Stok berubah sendiri: masuk saat Terima part, keluar saat invoice dibuat atau retur Dikirim, kembali saat invoice dibatalkan.
- Koreksi hasil hitung: hanya Pemilik/Admin, di kartu stok atau part katalog → Sesuaikan stok → Jumlah hasil hitung + Alasan → Konfirmasi jumlah stok baru. Peran lain minta Pemilik/Admin.
- Satuan part (mis. L, pcs, set) diisi di form part (Satuan). Tampil di kartu stok, daftar stok dan Hari ini; belum di baris pekerjaan dan cetakan.
- Oli bulk: isi jumlah liter yang benar di baris pekerjaan; jumlah bawaan katalognya 1, jadi baris yang tetap 1 biasanya berarti liternya belum diisi.

## 9a. Nomor part dan katalog (sejak 16 Nov 2026, update 150)

- Setiap part di pekerjaan harus dari katalog dan punya nomor part. Di halaman pekerjaan, **+ Baris manual… → + Part baru (ke katalog)** membuka form **Part baru**: Nama, No. part, Merek, harga modal dan harga jual (kosong = modal + markup) → **Masukkan ke katalog dan job**. Part masuk katalog (stok dilacak) lalu ke pekerjaan. Butuh hak mengubah katalog (Pemilik, Admin, Service advisor).
- No. part wajib, atau centang **Part ini tidak punya nomor part** → muncul pertanyaan "Yakin … tidak punya nomor part?" → **Ya, tidak punya nomor part**. Nomor buatan sendiri boleh (tulis dengan cara yang sama setiap kali). Nomor yang sudah dipakai part lain ditolak: pakai part itu.
- **Cek nama saat mengetik** (form Part baru dan Katalog → part): "Maksud Anda …?" (+ **Pakai ini**) dari kamus nama part atau ejaan katalog; peringatan bila nama terdengar seperti jasa (Ganti, Bongkar, Pasang…), berisi merek (masuk kolom Merek) atau berisi nomor part (masuk kolom No. part); part mirip yang sudah ada (**Pakai part itu**).
- **Katalog → Data master → Nama part**: kamus "Tertulis → Seharusnya" (mis. isuzu nmr 71 → Elf NMR71, mitsubishi engkel → Colt FE71, saringan oli → Filter oli). Semua staf melihat; hanya Pemilik/Admin yang menambah, mengubah dan menghapus.
- Cetakan invoice dan estimasi menulis nomor part dengan huruf kecil di bawah nama part.
- **Buat invoice ditolak** bila ada part yang diketik manual (belum di katalog) atau part katalog tanpa nomor part (dan tidak dicentang "tidak punya nomor part"). Dialog invoice menyebut part-nya. Hanya Pemilik/Admin yang bisa tetap membuat invoice dengan menulis alasan (alasan yang sama berlaku untuk PO belum diterima dan sisa part). Part yang dicentang "tidak punya nomor part" ditanyakan sekali lagi saat invoice: centang **Ya, sudah saya cek: part ini memang tidak punya nomor part**.
- Invoice lama (sebelum 16 Nov 2026) tidak berubah.

## 9. Invoice (Pemilik, Admin, Service advisor)

1. Pastikan servis yang disetujui sudah Selesai dan semuanya punya mekanik.
2. Kotak Status order → Buat invoice → periksa ringkasan → Buat invoice.

- Km keluar tidak ada lagi dan tidak diperlukan. Cetakan hanya menampilkan km masuk.
- **Km masuk wajib** sebelum invoice (sejak 10 Nov 2026). Bila km tidak bisa dibaca (truk diderek, odometer rusak): di halaman pekerjaan, di samping Km masuk, centang **Km tidak terbaca** dan isi alasannya. Cetakan menulis "Odometer: tidak terbaca". Mengisi km menghapus centangnya.
- Ditolak bila: masih ada servis Menunggu persetujuan, belum ada servis disetujui, servis disetujui belum punya mekanik, atau km masuk kosong (dan tidak dicentang Km tidak terbaca).
- **Ditolak juga bila part dari rak hanya sisa milik pembukuan lain** (sejak 12 Nov 2026, lihat bagian 6 "Sisa part dari PO"); alasan Pemilik/Admin yang sama berlaku untuk kedua penolakan.
- **Ditolak juga bila PO pekerjaan itu belum diterima semua** (sejak 11 Nov 2026): masih ada baris PO (juga draf dan pekerjaan luar) yang dipesan − diterima − dibatalkan > 0. Dialog invoice menyebut PO-nya dengan link: Terima part, atau batalkan yang belum datang. Hanya Pemilik/Admin yang bisa tetap membuat invoice dengan menulis alasan; alasan itu tercatat di invoice dan di Aktivitas.
- Peringatan (tidak menghalangi): part masih Rp 0, stok di rak tidak cukup (stok akan minus), melebihi batas kredit, perusahaan tanpa akun tagihan.
- Setelah terbit: nomor invoice = nomor pekerjaan + versi, mis. pekerjaan #100045 → **INV-100045-1**; bila di-void lalu dibuat lagi → INV-100045-2 (sejak 10 Nov 2026; invoice lama tetap INV-000001 … INV-000031); part keluar dari stok; pekerjaan, harga, keluhan, inspeksi dan persetujuan terkunci. Masih bisa: pembayaran, teknisi dan status kerja, catatan bengkel, service advisor, prioritas, No. faktur pajak, berkas, Tandai sudah diambil.
- Invoice salah: hanya Pemilik/Admin → Status order → Batalkan invoice + alasan. Nomor lama disimpan sebagai BATAL, pekerjaan kembali jadi estimasi, pembayaran jadi kredit perusahaan dan diterapkan lagi, part kembali ke stok. Perbaiki lalu Buat invoice lagi (nomor baru).
- Tutup tanpa invoice (menu … kanan atas): untuk estimasi yang tidak jadi, wajib alasan. Tidak bisa bila ada servis disetujui atau selesai, atau ada uang. Karena servis sekarang otomatis disetujui, Tolak atau hapus servisnya dulu. Buka kembali membatalkannya.
- Hapus estimasi: hanya Pemilik/Admin, untuk estimasi tanpa pembayaran atau invoice.
- No. faktur pajak (bengkel PKP): kotak Status order setelah invoice terbit, 13–20 angka dengan titik atau tanda hubung, satu nomor per invoice. Bisa diisi advisor, Kasir, Pemilik, Admin.
- Tandai sudah diambil (advisor, Pemilik, Admin) saat kendaraan dijemput; kartunya hilang dari Papan Kerja. Salah klik → Batalkan.
- **Berkas diterima** (sejak 12 Nov 2026; hanya Pemilik dan Admin yang melihat dan mengubahnya): service advisor menyerahkan salinan invoice yang distaples dengan PO, nota supplier dan lampiran oli drum. Pemilik/Admin menandainya di Pekerjaan → Invoice (saringan **Berkas belum diterima** / **Berkas sudah diterima**, saringan service advisor; centang beberapa invoice → **Tandai berkas diterima**, tanggal diterima (bawaan hari ini) dan catatan opsional, mis. "nota supplier belum ada") atau di halaman pekerjaan, kotak **Berkas** → **Tandai diterima** / **Batalkan**. Dasbor Pemilik/Admin: "Berkas invoice belum diterima" dengan jumlahnya. Invoice yang dibatalkan (void) kehilangan tandanya; invoice barunya perlu berkas baru. Staf lain tidak melihat status ini; bila advisor bertanya, minta mereka menanyakan ke Pemilik.
- PPN tidak ditampilkan bila nilainya Rp 0.

## 10. Pembayaran pelanggan (Kasir, Pemilik, Admin; bukan Service advisor)

- Buka pekerjaan → kotak Total → Pembayaran → Jenis (Pembayaran atau Pengembalian), Jumlah (terisi sisa tagihan), Metode (Transfer bank, Tunai, Kartu, Giro, Lainnya), Tanggal, Referensi, No. kuitansi → Simpan.
- Sebelum invoice: dicatat sebagai uang muka dan otomatis mengurangi tagihan saat invoice dibuat.
- Status: Belum dibayar → Dibayar sebagian → Lunas (kartu pindah ke kolom Lunas).
- Satu transfer untuk beberapa invoice: catat satu pembayaran di setiap invoice dengan referensi yang sama.
- Kotak Total → Kredit: Terapkan, Lepas (di invoice terbit hanya Pemilik/Admin), Terbitkan kredit baru (Pemilik/Admin). Kembalikan saldo sebagai uang: panel perusahaan → Cairkan kredit.
- Bukti transfer: kotak Berkas → Tambah bukti transfer (foto atau PDF, hanya terlihat bagian keuangan).
- Salah catat: uang muka bisa dihapus (ikon tempat sampah) lalu dicatat ulang; setelah invoice terbit hanya Pemilik/Admin yang bisa mengubah atau menghapus.
- Daftar: Pekerjaan → Invoice (Belum lunas, Lewat jatuh tempo, Lunas, Semua); Keuangan → Pembayaran.

## 11. Tagihan supplier (Pemilik, Admin, Service advisor, Kasir)

- Keuangan → Tagihan supplier: part yang sudah diterima tetapi belum dibayar, per supplier, dengan Harus dibayar, Lewat jatuh tempo, Jatuh tempo 7 hari ke depan.
- Centang baris (atau Pilih semua dari <supplier>) → Bayar yang dipilih → Dibayar tanggal, Metode, Referensi → Catat pembayaran.
- Dari PO: Bayar part yang datang, atau menu baris → Bayar.
- Jumlah dihitung dari yang benar-benar diterima, termasuk biaya core dan pajak; part yang diretur tidak ditagih.
- Salah bayar: Pembayaran terakhir di bawah daftar → Batalkan.
- PO yang dibayar langsung oleh PT tidak ada di Tagihan supplier (lihat bagian 11a).
- PO talangan (dibayar sopir dulu) juga tidak ada di daftar supplier. Bila perusahaannya membayar ke bengkel, PO itu muncul di bagian "Sopir yang harus diganti (oleh bengkel)" (PO, sopir, supplier, jumlah).

## 11a. PT yang membayar supplier sendiri, jasa tidak ditagih, drum oli

Banyak PT membayar suppliernya sendiri ("Part dibayar langsung"). Jasa tidak ditagih hanya untuk perusahaan yang dicentang "Jasa tidak ditagih"; perusahaan lain membayar jasa seperti biasa. Lihat pengaturan perusahaannya, jangan menebak.
- Armada → perusahaan → Ubah → "Cara perusahaan ini membayar":
  - **Part dibayar langsung oleh PT ke supplier**: PO pekerjaan untuk perusahaan ini otomatis bertanda "Dibayar PT". Tidak masuk Tagihan supplier dan tidak bisa dibayar dari bengkel. Cetakan PO menulis "Tagihan atas nama: <PT>".
  - **Jasa tidak ditagih**: di halaman pekerjaan, baris jasa tetap menunjukkan harganya dengan tulisan "tidak ditagih" di bawahnya; di cetakan invoice tertulis "tidak ditagih Rp 0" pada satu baris. Jasa tidak masuk total. Di bawah total tertulis "Nilai jasa tidak ditagih".
  - **PT pembayar**: isi bila beberapa perusahaan dibayar oleh satu PT. Kosong berarti perusahaan itu sendiri.
  - **Pembukuan** (sejak 10 Nov 2026): pembukuan di dalam PT pembayar tempat biaya perusahaan ini dicatat (mis. PIJ 1, PIJ 2, Ekspedisi Lintas, Umum, Kao, Horeka). Supplier tetap mengirim satu tagihan per PT, tetapi PO, invoice, Tagihan PT dan drum menunjukkan pembukuannya. Kosong berarti nama perusahaan itu sendiri.
- Di invoice perusahaan yang membayar langsung, part dan pekerjaan luar tetap tertulis dengan harganya. Di bawahnya ada baris "Dibayar langsung oleh <PT> (bukan ke bengkel)" (minus; part dan pekerjaan luar ke supplier, dan oli drum ke pemilik drum), jadi sisa tagihan ke bengkel hanya yang lain (mis. jasa yang ditagih).
- Di PO: bagian "Yang membayar supplier". PO pekerjaan: centang Dibayar langsung oleh PT (hanya untuk perusahaan yang "Part dibayar langsung"; perusahaan yang membayar ke bengkel tidak bisa). PO stok (mis. drum oli): ketik nama PT yang membayar, kosong berarti bengkel. Tidak bisa diganti bila bengkel sudah mencatat pembayaran di PO itu, atau bila pekerjaannya sudah di-invoice (void invoice-nya dulu; saat di-void, PO ikut pengaturan perusahaan yang sekarang).
- Dihitung per jumlah: bila PO yang dibayar PT hanya menutup sebagian baris (mis. pekerjaan butuh 3, PO PT 2; atau sebagian dibatalkan atau diretur ke supplier), sisanya dianggap dari bengkel (stok atau PO bengkel) dan ditagih ke perusahaan.
- Estimasi yang seluruhnya dibayar PT tidak ditandai Lunas sebelum dibuatkan invoice. Setelah di-invoice: sisa Rp 0, Lunas.
- Dasbor: "Tagihan bengkel bulan ini" hanya bagian bengkel. Kotak "Dibayar langsung oleh PT bulan ini" menunjukkan berapa yang dibayar setiap PT ke supplier di invoice bulan ini.
- Nama PT yang sama dengan huruf besar/kecil atau spasi berbeda (mis. "pt pulau indah jaya" dan "PT Pulau Indah Jaya") dihitung sebagai satu PT.
- Keuangan → **Tagihan PT**: daftar per bulan, per PT dan per supplier, berisi part dan pekerjaan luar yang diterima bulan itu di PO yang dibayar PT. Setiap baris menunjukkan pembukuannya, dan di bawah nama PT ada total per pembukuan. Pilihan pembukuan di atas menampilkan satu pembukuan saja (untuk dicetak bagi pembukuannya). Dipakai untuk mencocokkan tagihan akhir bulan dari supplier. Bengkel tidak mencatat pembayaran di sini. Hanya untuk yang boleh melihat harga modal atau membayar tagihan supplier.
- PO pekerjaan dan cetakannya menulis "Tagihan atas nama: <PT>" dan "Pembukuan: <pembukuan perusahaan>". PO stok (mis. drum) punya pilihan Pembukuan di bawah nama PT yang membayar (kosong = seluruh PT).
- Invoice perusahaan yang membayar langsung menulis PT pembayar dan Pembukuan di bagian Tagihan kepada.
- Part & stok → **Drum**: setiap drum oli bulk (oli, liter, harga per liter, PT dan pembukuan yang membayar, tanggal dibuka; harga bisa ditandai **harga perkiraan**). Oli yang terpakai di pekerjaan yang sudah di-invoice mengisi drum dari yang paling lama, dan tercatat saat invoice dibuat (invoice lain tidak mengubahnya; hanya menambah, menghapus atau mengubah liter/tanggal drum yang menghitung ulang). Setiap drum menunjukkan sisa, terpakai, per perusahaan, dan "<PT · pembukuan> membayar ke <PT · pembukuan>: … L = Rp …" untuk oli yang dipakai pembukuan lain, juga di dalam satu PT (mis. PIJ 2 membayar ke PIJ 1 untuk drum Meditran). Drum tanpa pembukuan milik seluruh PT. Oli di pekerjaan yang belum di-invoice belum dihitung. Tambah, ubah, hapus drum: yang boleh mengelola inventaris.
- **Ganti oli sebelum aplikasi** (dicatat 13 Nov 2026, sekali impor, tanpa layar isian): ganti oli dari drum oli mesin SAE 40 (United), perseneling SAE 90 dan gardan SAE 140 yang dilakukan sebelum aplikasi dipakai (sebelum 2 Nov 2026). Tidak ada invoice dan tidak dihitung sebagai penjualan. Liter ini dihitung lebih dulu di drum (sebelum invoice), jadi PT yang memakainya berutang ke pemilik drum (halaman Drum: "termasuk n L sebelum aplikasi"; Cetak tagihan: baris "Sebelum aplikasi" dengan km; Tandai lunas dan "sisa" di Tagihan PT ikut menghitungnya). Juga tampil di panel kendaraan ("Ganti oli sebelum aplikasi"), Riwayat servis, Rekap servis (baris "Sebelum aplikasi", nilainya dalam kurung, tidak masuk total; hanya bila Oli drum dicentang) dan Laporan → Biaya armada (bagian tersendiri di bawah tabel). Untuk menambah atau mengubahnya, hubungi Pemilik (tidak ada layar isian).
- **Drum menurut tanggal** (sejak 16 Nov 2026): setiap ganti oli (invoice atau sebelum aplikasi) masuk ke drum yang terbuka pada hari itu (dibuka ≤ hari itu dan belum habis sebelum hari itu); bila ada beberapa, yang paling lama dulu. Tidak tumpah ke drum berikutnya: bila liternya melebihi isi drum, drum itu tertulis merah **lebih dari isi: n L** ("Cek liternya atau tanggal drum"). Hari tanpa drum yang terbuka: drum paling lama yang masih ada isinya, seperti sebelumnya.
- **Tagihan oli lama** (Part & stok → Drum, tombol di kanan atas): tagihan sekali untuk oli drum yang dipakai sebelum aplikasi (sebelum 2 Nov 2026). Hanya baris "Sebelum aplikasi", satu halaman per pembukuan yang memakai oli drum pembukuan lain, totalnya hanya baris itu (tanpa "sejak drum dibuka" atau "sudah dibayar"). Oli di invoice mulai 2 Nov tidak ada di sini, tetapi di Tagihan bulanan; oli lama tidak pernah masuk Tagihan bulanan. Tombol **Tagihan drum biasa** kembali ke tagihan drum biasa.
- **Habis tanggal** di form drum (opsional): saat drum habis. Sejak update 155 lebih baik pakai **Tutup drum** (di bawah).
- **Drum dibuat saat terima PO** (sejak update 155, Desember 2026): di jendela Terima part sebuah PO stok, setiap baris oli curah (satuan L) punya kotak **Oli curah: drum** dengan pilihan **Drum baru** (bawaan bila PO sudah ada PT pembayar), **Tambah ke drum dari PO ini** (sisa kiriman yang datang belakangan) atau **Bukan drum**. Drum baru: **Jumlah drum** (mis. 400 L = 2 drum @200 L), **Mulai dipakai** (bawaan tanggal diterima); harga per liter = harga beli baris itu + PPN, pemilik = PT · pembukuan yang membayar PO, drum terhubung ke baris PO itu (halaman Drum: "PO …"). PO tanpa PT pembayar: isi "Dibayar oleh" di PO dulu. Di kotak itu juga daftar drum oli yang sama yang masih buka: centang **Sudah habis** untuk menutupnya pada hari drum baru mulai dipakai (dengan pilihan sesuaikan isi / bagi kekurangan seperti Tutup drum). Gemuk atau Bahan bengkel di PO yang sama tidak mendapat kotak drum.
- **Aturan drum (sejak update 155):** oli di pekerjaan masuk ke drum paling lama yang masih buka pada hari itu, berapa pun yang sudah keluar dari drum itu; tidak pernah pindah ke drum yang baru dibuka. Pada hari sebuah drum ditutup, drum yang ditutup diisi dulu sampai isinya, sisanya ke drum berikutnya.
- **Tutup drum** (halaman Drum, yang boleh mengelola inventaris): pilih tanggal habis; tampil isi drum vs terhitung di pekerjaan dan selisihnya terhadap **toleransi** (bawaan ±5%, Pengaturan → Pekerjaan & part → Toleransi drum; di luar toleransi ditandai ⚠ untuk dicek). **Lebih** dari isi: tetap di drum itu dan ditagih ke truk yang memakainya; centang "Jadikan isinya … L yang terhitung" mengubah isi drum (isi saat beli tetap tertulis "beli … L"). **Kurang**: bawaannya **dibagi ke PT/pembukuan pemakai** sesuai bagian pemakaiannya, dengan harga drum (baris "Bagian kekurangan drum" di Cetak tagihan, Tagihan bulanan dan Tagihan PT pada bulan drum ditutup); bila tidak dicentang, ditanggung pemilik. Catatan opsional. Salah tutup: **Buka lagi**.
- **PO oli tanpa drum** (halaman Drum, paling atas bila ada): oli curah yang sudah diterima di PO stok tetapi belum dibuat drumnya. **Buat drum** membuka form drum yang sudah terisi dari PO (oli, liter, harga, PT, tanggal) dan menghubungkannya ke PO; **Tidak perlu drum** menghapusnya dari daftar (mis. oli kemasan).
- **Lampiran oli drum** (sejak 12 Nov 2026): invoice yang memakai oli drum dicetak bersama satu lembar terpisah "Pemakaian oli drum · Lampiran invoice INV-…": per baris oli, drum milik siapa, liter, harga per liter, jumlah, total, dan "Bayar ke <PT · pembukuan>" atau "Drum sendiri"; di bawahnya "Pembayaran oli drum: bayar Rp … ke …" dan tanda tangan Service advisor, Mekanik dan Sopir; baris kedua Kasir dan Buku besar (di bawahnya nama PT · pembukuan yang membayar; sejak update 160). Invoice-nya sendiri tidak lagi menyebut oli drum. Di halaman cetak bisa dipilih **Invoice + lampiran oli drum** atau **Lampiran oli drum saja**. Harga yang masih perkiraan ditandai. Bila harga drum diperbaiki, cetakan berikutnya ikut harga baru.
- **Tagihan satu drum** (sejak update 155): tombol **Cetak tagihan** di setiap drum di halaman Drum. Judul TAGIHAN OLI DRUM, di kepala "Drum: <oli> · milik <PT · pembukuan>" dan "dibuka <tanggal> – habis <tanggal>" (atau "masih dipakai"). Halaman pertama **Ringkasan drum** (dibeli, terhitung, selisih dan toleransi, harga per liter, PO, liter dan jumlah per pembukuan, bagian kekurangan, Lunas/sisa). Lalu satu halaman per pembukuan pemakai: semua oli dari drum ini sejak dibuka sampai habis (termasuk sebelum aplikasi dan bagian kekurangan), dikurangi yang sudah dibayar, terbilang dan tanda tangan. Ini tagihan yang dibayar PT; supaya oli yang sama tidak ditagih dua kali, Tagihan bulanan memakai pilihan oli drum **per drum habis**.
- **Tagihan oli drum** (sejak 11 Nov 2026): Part & stok → Drum → **Cetak tagihan**: satu lembar per pembukuan yang memakai oli drum PT/pembukuan lain (tiap invoice: tanggal, truk, liter, jumlah; total, sudah dibayar, sisa), pilih drum, pembukuan dan periode, unduh CSV; pemakaian sendiri pemilik drum dicetak terpisah sebagai info. Tanpa periode: semua sejak drum dibuka (termasuk oli sebelum aplikasi), dikurangi yang sudah dibayar. Dengan periode (sejak 17 Nov 2026): hanya oli di invoice periode itu, totalnya hanya periode itu; oli sebelum aplikasi tidak ikut (ada di Tagihan oli lama), pembukuan yang tidak memakai oli di periode itu tidak dicetak, dan pembayaran tidak dikurangkan (dicatat per drum, bukan per bulan): tagihan, sudah dibayar dan sisa sejak drum dibuka hanya tertulis sebagai info di bawah total. **Tandai lunas** (Pemilik/Admin) mencatat pembayaran antar PT/pembukuan; di halaman Drum tertulis Lunas atau "dibayar …, sisa …".
- **Tagihan bulanan** (sejak 16 Nov 2026; Keuangan → **Tagihan bulanan** untuk Pemilik/Admin; di Dasbor untuk fleet manager yang diberi "Lihat tagihan & biaya" untuk pembukuannya sendiri): satu tagihan per pembukuan. Pilih periode (bawaan **Bulan lalu**; Bulan ini; Pilih tanggal), pembukuan, dan **Oli drum: per bulan** (oli drum di invoice periode itu) atau **per drum habis** (semua oli drum yang habis di periode itu; drum yang masih terbuka hanya dicantumkan) → **Cetak**, atau **Cetak semua** (setiap pembukuan yang ada isinya, masing-masing mulai halaman baru).
  - Halaman 1 Ringkasan: Invoice dari bengkel (jumlah, kendaraan, total, dibayar PT langsung, jasa tidak ditagih, **Bayar ke bengkel**); Bayar ke tiap supplier (PO yang dibayar PT, diterima di periode itu); Oli drum dua arah (Buku ini membayar / Buku ini dibayar, satu baris per pembukuan); Talangan per sopir. Bila ada invoice sebelum periode yang belum lunas: baris **Tunggakan sebelumnya** (sejak 18 Nov 2026). "Bayar ke bengkel" adalah sisa per tanggal cetak. Lalu kotak **Dibayar buku ini** (supplier + oli drum + sopir (talangan) + bengkel + tunggakan sebelumnya) dan, bila pembukuan itu juga menerima oli drum, kotak **Diterima buku ini**. Tanda tangan "Disiapkan oleh (bengkel)", "Kasir" dan "Buku besar" (di bawah Kasir dan Buku besar nama PT · pembukuan; sejak update 160). Bila ringkasan lebih dari satu halaman, setiap bagian tetap utuh dan total serta tanda tangan selalu ikut bagian terakhir.
  - Lalu Rincian di halaman baru: setiap invoice; baris PO menurut tanggal diterima (tanpa no. nota supplier); baris oli drum; talangan. Setiap baris punya kotak centang untuk dicocokkan kasir PT dengan berkasnya. Tanpa harga modal atau margin bengkel.
  - Pengaturan → Pekerjaan & part → **Tagihan bulanan: oli drum** = pilihan awal (per bulan / per drum habis).
- **Bahan bengkel** (sejak update 152; Keuangan → **Bahan bengkel**; yang melihat harga modal atau membayar tagihan supplier): bahan habis pakai yang kecil (majun, sarung tangan, WD-40, **gemuk per pail**, dll.) tidak dimasukkan ke katalog atau stok dan tidak dibagi per barang. Sejak update 154 **setiap belanja ada di PO stok**, supaya kasir PT membayar supplier dari satu PO (juga muncul di Tagihan PT di bawah suppliernya):
  - Nota kecil: **Tambah belanja** (tanggal, total nota termasuk PPN, **supplier dari daftar**, PT · pembukuan yang membayar, biasanya PIJ 1, kadang PBJ 1, barang, no. nota). Aplikasi membuat PO stok kecil yang langsung diterima. Toko yang bukan supplier: pilih **Retail Shop**. Belanja ini bisa diubah atau dihapus (PO-nya dibatalkan) dari Bahan bengkel selama bulannya belum ada pembayaran.
  - **Dibayar supir dulu** (sejak update 154): di Tambah belanja switch **Dibayar dulu oleh** menyala sebagai awal (biasanya supir menalangi); isi nama supirnya. Di Tagihan PT jumlahnya tampil sebagai talangan yang diganti ke supir.
  - Faktur yang berisi barang lain juga (mis. oli drum dan gemuk dalam satu faktur): satu PO stok biasa yang dibayar PT · pembukuan; baris gemuknya ditambah sebagai **Part di luar katalog** dengan switch **Bahan bengkel (dibagi ke semua buku)** menyala. Baris bahan bengkel tidak masuk katalog atau stok.
  - Dicatat mulai November 2026. Halaman Bahan bengkel dan cetakannya mulai dengan **Siapa bayar siapa** (per PT · pembukuan yang menagih, totalnya di bawah, lalu yang masih harus dibayar tiap pembukuan), lalu satu bagian per pembeli (belanja per PO dan pembagiannya); bisa **pilih buku** dan **Tiap pembeli halaman baru**.
  - Akhir bulan, total belanja bulan itu dibagi ke semua pembukuan menurut **jumlah kendaraan** pada hari terakhir bulan (kendaraan perusahaan yang "Part dibayar langsung", tidak dijual/nonaktif, dan "Dihitung untuk bahan bengkel" menyala). Belanja tiap PT pembayar dibagi sendiri-sendiri; pembulatan rupiah ke sisa terbesar sehingga jumlahnya pas. Bagian pembukuan pembayar sendiri tidak ditagih.
  - Setiap pembukuan mendapat **satu baris sebulan** di Tagihan bulanan: "Bahan bengkel – <bulan> · bayar ke <PT · pembukuan>", dengan "n dari N kendaraan · dibeli Rp …" dan sisanya; rinciannya (nota, jumlah kendaraan per pembukuan, plat buku itu) di halaman Rincian. Tagihan PT juga menunjukkannya. PBJ 1, PBJ 2 dan PBJ 3 terpisah.
  - Bulan yang belum selesai masih **sementara**. **Tandai lunas** per pembukuan (Pemilik/Admin, setelah bulannya selesai). Bulan yang sudah ada pembayaran terkunci: belanja dan jumlah kendaraannya tidak bisa diubah sampai pembayarannya dihapus.
- **Insentif staf** (sejak update 154; Keuangan → **Insentif**, hanya Pemilik/Admin; yang ikut dipilih di Pengaturan → Insentif staf & foto nota): (1) **Booking tercek** Rp 5.000 per booking (batas Rp 100.000 sebulan, bisa tanpa batas): dihitung bila booking dibuat sehari sebelumnya atau ≥ 2 jam sebelum jam janji, truk belum ada pekerjaan terbuka (km masuk) saat booking dibuat, truk benar datang hari itu (km masuk), dan kolom **Dihubungi** (nama fleet manager yang ditelepon + jamnya) di form janji servis diisi sebelum jam janji; satu booking per truk per hari; Pemilik/Admin bisa mencoret booking setelah menelepon balik. (2) **Data bersih** Rp 50.000 bila dokumen yang salah ≤ 3% dari dokumen yang diterbitkan orang itu sebulan (invoice dibuat, PO dikirim, part diterima). Kesalahan dihitung saat diterbitkan, perbaikan sebelumnya tidak dihitung: km masuk kosong, servis tanpa mekanik, part Rp 0, part ketik bukan katalog, baris PO Rp 0, part datang tapi tidak ada di pekerjaan, diterima tanpa foto nota (kesalahan advisor), nota menyusul yang datang (atau belum ada) setelah batas hari. Kartu **Bonus bulan ini** di Dasbor untuk yang ikut (perkiraan sampai bulannya dikunci). Desember 2026 percobaan: angka ditampilkan, belum dibayar.
  - Kendaraan: switch **Dihitung untuk bahan bengkel** di form kendaraan (Pemilik/Admin; mati untuk kapal DA 0000, dompeng DA 0001 dan PT. Putra Niaga Bersama untuk sementara). Koreksi untuk satu bulan saja: Bahan bengkel → Tampilkan kendaraan per buku → **Jangan hitung bulan ini** / **Hitung bulan ini** (Pemilik/Admin).
  - **Gemuk** termasuk bahan bengkel: di pekerjaan, greasing cukup sebagai nama jasa, tanpa baris gemuk. Bahan bengkel jangan dimasukkan ke pekerjaan (nanti ikut ditagih di invoice dan dibagi juga).
- Tagihan PT juga punya **Oli dari drum · bayar ke <PT · pembukuan>** (oli dari invoice bulan itu, masuk total pembukuan) dan di sisi pemilik drum "Akan diterima"; PO talangan tampil sebagai "Dibayar sopir dulu: <nama>".
- Bila harga drum diubah, Axle menawarkan mengubah harga katalog oli itu (jual dan modal) dan oli di pekerjaan yang belum di-invoice. Invoice yang sudah ada tidak berubah.
- Laporan → Penjualan menampilkan "Jasa tidak ditagih (tidak masuk total)", "Dibayar langsung oleh PT: supplier dan oli drum (masuk total)" dan kotak **Bagian bengkel** (total dikurangi yang dibayar PT langsung, sama seperti Dasbor) bila ada.
- PPN saat bengkel bukan PKP (Pengaturan → Status PKP = Non-PKP): bengkel tidak bisa mengkreditkan PPN supplier, jadi PPN itu bagian dari harga modal.
  - Di PO, harga per baris adalah harga supplier sebelum PPN; PPN supplier ditambahkan di total PO, sama seperti tagihan supplier.
  - Di pekerjaan, harga modal dari PO = harga PO + PPN-nya (mis. Rp 100.000 + 11% = Rp 111.000). Harga modal yang diketik di pekerjaan masuk ke PO tanpa PPN. Di jendela Pesan part, ketik harga termasuk PPN.
  - Invoice bengkel tidak memuat PPN.
  - Supplier yang tidak mengenakan PPN: Part & stok → Pemasok → matikan "Mengenakan PPN". PO barunya 0% PPN.
  - Satu tagihan berbeda (mis. kali ini tanpa PPN): di halaman PO, centang/hapus "Supplier mengenakan PPN di tagihan ini". Tidak bisa diubah setelah bengkel mencatat pembayaran di PO itu, atau bila ada retur.

## 11b. Buku kas (hanya Pemilik; sejak update 162, Januari 2027)

- Keuangan → **Buku kas**: uang masuk dan keluar rekening bengkel sendiri, dengan saldo berjalan dan No. bukti per baris (KAS-001). Hanya Pemilik yang bisa membuka dan mengubahnya.
- Pertama kali: isi hari pertama dan saldo di awal hari itu → **Mulai** (nanti bisa diubah lewat roda gigi di halaman itu).
- Tulis baris: Uang keluar atau Uang masuk, Tanggal, Jumlah, **Untuk apa**, Keterangan, PT atau truk (boleh kosong), Foto struk → Simpan. Pilihan yang belum ada: **+ Tulis yang baru…**; ganti nama atau sembunyikan lewat **Atur pilihan "Untuk apa"**.
- Muncul sendiri: pembayaran perusahaan ke bengkel dan pembayaran bengkel ke supplier. Yang dibayar PT langsung ke supplier tidak masuk. Tanggal dan jumlahnya diubah di pembayarannya; bila tidak lewat rekening ini (mis. tunai), buka barisnya → **Jangan hitung baris ini**.
- Baris tidak dihapus: **Batalkan baris ini** dengan alasan; baris tetap ada, dicoret, dan bisa dikembalikan.
- **Cocokkan dengan bank**: isi saldo di rekening koran (catatan boleh kosong) → Simpan; Axle menulis Cocok atau Selisihnya. Setiap pencocokan tetap ada di **Riwayat pencocokan, semua bulan** (sejak update 163): kapan, siapa, saldo buku dan bank saat dicek, dan saldo buku sekarang bila barisnya berubah sesudahnya. Salah isi: klik barisnya → **Batalkan pencocokan ini** dengan alasan.

## 12. Kalender (Pekerjaan → Kalender) dan janji servis (buat/ubah: Pemilik, Admin, Service advisor; lainnya melihat)

- Tampilan Hari (satu kolom per mekanik), Minggu, Bulan. Panel Permintaan berisi janji berstatus Diminta.
- Buat: klik slot kosong atau + Janji (atau + → Janji servis baru, atau Janji servis di panel perusahaan). Cari perusahaan, plat atau sopir → kendaraan → tautkan pekerjaan yang ada atau + Buat estimasi baru (Keluhan pengemudi, satu per baris) → mekanik, status, catatan → Buat janji.
- Status janji: Diminta, Terjadwal, Dikonfirmasi (pekerjaan jadi Dijadwalkan), Tiba (pekerjaan jadi Sudah datang), Batal, Tidak datang. Cara utama menandai truk datang: isi km masuk.
- Seret janji untuk memindah waktu (di tampilan Hari juga mengganti mekanik). Hanya pada jam buka, paling lama 14 hari.

## 13. Kendaraan dan jadwal servis (ubah: Pemilik, Admin, Service advisor)

- Armada → Kendaraan → Tambah kendaraan: perusahaan, plat, merek, model, tahun, jenis, bahan bakar, VIN, odometer, sopir. Klik kendaraan untuk panelnya (Ringkasan, Pekerjaan, Inspeksi; jadwal servis, riwayat kepemilikan, Servis terakhir).
- Pindahkan ke PT lain: riwayat ikut. Tidak bisa selama ada uang muka perusahaan lama di pekerjaan terbuka.
- Hapus kendaraan ini: hanya Pemilik.
- Jadwal servis berkala: panel kendaraan → Tambah jadwal → Paket servis (opsional), nama, Setiap (km) dan/atau bulan, kapan terakhir dikerjakan. Jadwal maju sendiri saat servisnya selesai di sebuah pekerjaan. Status Terlambat, Segera, Aman, Belum pernah, Dinonaktifkan. Batas "segera" diatur di Pengaturan → Invoice & penomoran.
- Armada → Perlu dipanggil: kendaraan Terlambat atau Segera jatuh tempo → Buat janji atau Buat pekerjaan.

## 14. Pelanggan / perusahaan (ubah: Pemilik, Admin, Service advisor)

- Setiap perusahaan (PT/CV) adalah satu pelanggan dengan tagihannya sendiri; kendaraan milik satu perusahaan.
- Pelanggan punya tab: Pelanggan, Kendaraan, Jadwal servis, Repair order, Invoice, Pembayaran, Servis ditunda.
- + Pelanggan: Nama perusahaan (singkat), Jenis pelanggan, Nama badan usaha (di invoice), NPWP, Alamat penagihan, Termin pembayaran (kosong = bawaan), Batas kredit, Akun tagihan, Bebas pajak, Catatan penting, kontak.
- Panel perusahaan: Tambah kontak, Pekerjaan baru, Tambah kendaraan, Janji servis, Daftar kendaraan, Kendaraan + riwayat servis, Nota kredit (Pemilik/Admin), Cairkan kredit (Kasir, Pemilik, Admin).
- Hapus perusahaan atau kontak: hanya Pemilik (perusahaan yang masih punya kendaraan tidak bisa dihapus).

## 15. Laporan

Pilih periode dan perusahaan; Unduh CSV untuk Excel.
- Penjualan, Umur piutang, Pembayaran diterima: Pemilik, Admin, Service advisor, Kasir.
- Teknisi, Biaya armada, Kepatuhan servis: Pemilik, Admin, Service advisor.
- Laba, Inventaris (memuat harga modal): Pemilik, Admin, Service advisor.
- **Rekap servis** (sejak 12 Nov 2026): Pemilik, Admin, Service advisor, Kasir. Apa yang dikerjakan pada kendaraan tiap perusahaan dengan harganya, dari invoice yang terbit di periode itu (menurut tanggal invoice; invoice batal tidak termasuk). Saringan: periode, PT pembayar, Pembukuan, Perusahaan, Kendaraan; jenis Part, Jasa, Pekerjaan luar, Oli drum, Lain-lain (diskon, harga paket, biaya, pajak). Tampilan **Ringkas** (per kendaraan: kunjungan, jumlah per jenis, total, kunjungan terakhir, km ditempuh dan Rp per km), **Per invoice** (tanggal, nomor, km, pekerjaan, total) atau **Rinci** (setiap servis dan baris). Jasa yang tidak ditagih tertulis Rp 0 dengan nilainya. "Satu perusahaan per halaman", Unduh CSV, Cetak (membuka halaman cetak). **Tampilkan harga modal** (modal dan laba) hanya untuk Pemilik/Admin; dengan harga modal, tampilan Ringkas dicetak mendatar. Kolom jenis yang Rp 0 di seluruh cetakan tidak ditampilkan (disebut di bawah judul). Juga dari panel perusahaan: tombol **Rekap servis** (tahun ini, perusahaan itu).

## 16. Hari ini (semua staf; isinya mengikuti hak peran)

Dasbor → Hari ini, atau Lihat rincian hari ini di Dasbor: Pekerjaan dibuka, Invoice dibuat, Uang masuk, Masih di bengkel (dengan "Menunggu apa"), Part keluar dari stok, Part datang, Tagihan supplier ≤ 7 hari. Hari lain lewat panah atau Tanggal; Cetak. Uang hanya untuk yang melihat laporan; nilai part untuk yang melihat harga modal. Cocok untuk penutupan hari.

Dasbor: Hari ini (janji, Di bengkel = truk yang benar-benar ada, Menunggu part, Siap dibuatkan invoice), Keuangan (tidak untuk Teknisi/Hanya lihat), Perlu perhatian.

## 17. Papan kerja (Pekerjaan → Papan kerja) dan "Menunggu apa"

- Semua pekerjaan yang masih di bengkel (belum diambil, tidak ditutup), satu kolom per status. Tampilan Kanban atau Daftar. Saringan: kotak cari (pekerjaan, perusahaan, plat, sopir, kontak), Semua mekanik, Semua service advisor, Semua prioritas.
- Kartu: nomor, perusahaan, plat · sopir, janji, prioritas, persetujuan menunggu, teknisi, servis selesai, jam, total, Menunggu apa. Menu … kartu: Buka pekerjaan, Pindah ke …, Buat janji, Tandai sudah diambil, Cetak.
- Arti "Menunggu apa" dan langkahnya:
  - Belum datang (km masuk kosong) / Belum datang · janji …: isi km masuk saat truk tiba.
  - Persetujuan: N servis menunggu: catat persetujuan.
  - Part: … · PO … · supplier · dipesan …: tunggu part, lalu Terima part di PO (klik tulisannya).
  - Menunggu part (belum ada PO): buat PO lewat Pesan part / sublet, atau ubah status bila tidak perlu.
  - PO … belum dikirim ke supplier: buka PO → Tandai dipesan.
  - Belum ada pekerjaan: isi servis dari paket atau tambah part/jasa.
  - Mekanik belum dipasang (N servis): pasang mekanik.
  - <mekanik>: N servis belum selesai: tunggu mekanik; tandai Selesai bila sudah.
  - N part masih Rp 0: isi harganya sebelum invoice.
  - Siap dibuatkan invoice: Buat invoice.
  - Sudah di-invoice · menunggu diambil: Tandai sudah diambil saat truk dijemput.

## 18. Cetak

- Pekerjaan → Cetak → Estimasi atau Invoice + bahasa (Bahasa Indonesia/English) → Cetak. Untuk WhatsApp/email pilih "Simpan sebagai PDF" di jendela cetak browser.
- Invoice memuat rekening bank, pembayaran, sisa tagihan, sopir, tanda tangan dalam 2 baris: Service advisor · Mekanik · Sopir, lalu Pimpinan · Kasir · Buku besar (di bawah Kasir dan Buku besar tercetak PT · pembukuan yang membayar; sejak update 160). Harga modal tidak pernah tercetak.
- Cetak PO: menu … di PO. Riwayat servis, Daftar kendaraan, Kendaraan + riwayat servis: panel kendaraan/perusahaan.
- Invoice/estimasi dicetak per halaman A4 (sejak 10 Nov 2026): tanda tangan selalu di halaman 1. Bila semua servis muat di halaman 1, halaman 1 berisi total lengkap; bila servis berlanjut, halaman 1 berisi ringkasan dan halaman berikutnya bertanda "Lanjutan" dengan kotak paraf. Kolom Diskon tidak dicetak bila tidak ada diskon. Nomor halaman "Halaman x dari N".
- Semua cetakan lain (PO, riwayat, Tagihan PT, Hari ini, Laporan) punya margin dan nomor halaman, tanpa tombol atau kotak isian; tabel tercetak penuh dengan judul kolom di tiap halaman. Laporan punya tombol Cetak dan dicetak mendatar.

## 19. Pengaturan dan pengguna

Semua staf bisa membuka Pengaturan (roda gigi); hanya Pemilik/Admin yang mengubah, lalu Simpan perubahan. Bagian: Profil bengkel, Tampilan, Bahasa & cetak, Jam buka, Invoice & penomoran (termasuk Pekerjaan & part: Setujui pekerjaan otomatis, Keluhan otomatis jadi servis, Status pekerjaan bergerak sendiri, Markup part bawaan), Biaya & pajak, Tarif jasa, Pengguna & akses, Impor data.

- Markup part bawaan (saat ini 0%): part katalog baru dan part yang diketik diberi harga modal + markup. Terapkan …% ke semua part…: hanya Pemilik.
- Pengguna & akses (Pemilik/Admin): Undang pengguna → nama, email, username, peran → Cara masuk pertama kali: Undangan lewat email (Kirim undangan) atau Kata sandi sementara (tanpa email) (Buat login; orangnya lalu membuat kata sandi sendiri). Atur ulang kata sandi = kata sandi sementara baru. Nonaktifkan untuk yang keluar; Hapus hanya akun salah buat. Fleet manager: centang perusahaannya (Perusahaan… untuk mengubah); hentikan dengan Nonaktifkan, jangan ganti ke peran staf. Sejak 16 Nov 2026 setiap login fleet manager punya dua centang: **Setujui servis** (bawaan menyala; hanya berarti bila persetujuan otomatis dimatikan) dan **Lihat tagihan & biaya** (bawaan mati): Tagihan bulanan pembukuan perusahaan yang ditautkan, hanya lihat dan cetak. Dipakai untuk kasir internal PT; pimpinan PT ditautkan ke semua perusahaannya.
- Jam pakai aplikasi untuk staf (Pemilik/Admin, di bawah Pengguna & akses): Batasi staf sesuai jam buka bengkel; Izinkan lembur (pilih orang, sampai tanggal/jam, paling lama 2 hari ke depan; Akhiri sekarang); daftar Dipakai di luar jam kerja.
- Impor data (Pemilik/Admin): Unduh templat → isi → CSV UTF-8 → Pilih berkas CSV… → Impor.

## Istilah dan status

- Estimasi: belum di-invoice. Dijadwalkan: ada janji, truk belum datang. Sudah datang: truk di bengkel (km masuk terisi). Dikerjakan: mekanik bekerja. Menunggu part: part dipesan belum datang. Selesai: siap invoice. Di-invoice: invoice terbit (otomatis). Lunas: dibayar penuh (otomatis).
- Pembayaran: Belum dibayar, Dibayar sebagian, Lunas, Lewat jatuh tempo.
- Ditutup: ditutup tanpa invoice. Sudah diambil: truk sudah dijemput, hilang dari Papan Kerja.
- Persetujuan servis: Menunggu, Disetujui, Ditunda, Ditolak. Status kerja servis: Belum, Dikerjakan, Selesai.
- Status PO: Draf, Dipesan, Sebagian datang, Sudah datang, Dibatalkan. Baris PO: Menunggu, Sebagian diterima, Diterima, Dibatalkan.
- Di rak: jumlah fisik di rak, termasuk part yang sudah masuk estimasi terbuka. Tersedia: di rak dikurangi kebutuhan estimasi terbuka (bisa minus). Dipesan: di PO yang belum datang. Di estimasi: dibutuhkan estimasi terbuka.
- Uang muka: bayar sebelum invoice. Kredit: saldo perusahaan (dari invoice batal atau nota kredit). Sublet: pekerjaan luar. Core: part lama dikirim balik untuk refund. Part di luar katalog: diketik manual, tidak dihitung stok.
- Sisa part: part dari PO yang dibayar PT yang tidak dipakai pekerjaannya; dicatat milik PT · pembukuan itu (bagian 6). Fitur "titipan" terpisah tidak ada.

## Tanya jawab

- **"1 di rak" di PO tapi part tidak bisa dipakai / stok minus.** "Di rak" menghitung semua yang fisik ada, termasuk part yang sudah masuk pekerjaan lain yang belum di-invoice. Lihat Tersedia di Part & stok → Stok atau Kartu stok; bisa lebih kecil atau minus.
- **Status pekerjaan tidak bergerak.** Km masuk belum diisi. Isi Odometer masuk di halaman pekerjaan; status langsung Sudah datang (bila masih Estimasi/Dijadwalkan).
- **Km keluar di mana?** Sudah dihapus; tidak perlu untuk invoice.
- **Buat invoice ditolak.** Baca pesannya: biasanya servis disetujui belum punya mekanik, masih ada servis Menunggu, atau tidak ada servis disetujui.
- **Ada peringatan part Rp 0.** Isi harga part bila harus ditagih; invoice tetap bisa dibuat.
- **Part datang tapi tetap Menunggu part.** Cek semua baris PO sudah diterima, atau status itu dipasang manual; ubah di Alur kerja.
- **Harga part belum tahu saat pesan.** Pesan dengan harga Rp 0; ketik harga modal di pekerjaan atau di PO saat sudah tahu, yang lain ikut berubah (selama belum dibayar).
- **Part ditambah di PO tapi tidak muncul di invoice.** Baris itu belum ada di pekerjaan: klik **Masukkan ke pekerjaan** di PO atau di kotak Pesanan part.
- **Service advisor ingin mencatat pembayaran.** Tidak bisa; Kasir, Pemilik atau Admin yang mencatat. Advisor bisa membayar tagihan supplier.
- **Invoice salah.** Minta Pemilik/Admin Batalkan invoice, perbaiki, buat invoice lagi.
- **Tidak bisa Tutup tanpa invoice.** Ada servis disetujui (otomatis) atau selesai, atau ada uang. Tolak/hapus servisnya atau kembalikan uangnya dulu.
- **Stok di Axle beda dengan rak.** Pemilik/Admin: Sesuaikan stok dengan alasan. Kecuali oli bulk: minus memang disengaja.
- **Part sisa dari PO PT A.** Otomatis dicatat milik PT A · pembukuannya (lihat di PO: "disimpan untuk …"). Pekerjaan PT A berikutnya memakainya dulu; pembukuan lain tidak bisa memakainya tanpa alasan dari Pemilik/Admin. Beri juga label di rak.
- **Invoice ditolak: "Sisa part di rak milik pembukuan lain".** Part yang diambil dari rak hanya sisa milik PT/pembukuan lain. Pesan part sendiri (PO untuk pekerjaan ini), atau minta Pemilik/Admin membuat invoice dengan alasan.
- **Oli mesin bulk SAE 40 ada dua.** Sejak 6 Nov ada drum baru "Oli mesin bulk SAE 40 Meditran S" (Pertamina); pilih yang itu di pekerjaan. Yang lama tetap ada dengan stok minus.
- **Tidak bisa menghapus kendaraan/perusahaan/kontak.** Hanya Pemilik.
- **"Di luar jam kerja".** Minta Pemilik/Admin Izinkan lembur.
- **Fleet manager salah memutuskan.** Staf mencatat keputusan baru dengan Catat persetujuan (bisa Kembalikan ke menunggu).
- **Siapa yang mengubah sesuatu?** Tab Aktivitas di pekerjaan, atau Lihat riwayat perubahan.

## Tanya Claude (bantuan ini)

- Ikon gelembung percakapan di kanan atas, di sebelah kiri roda gigi Pengaturan. Bisa dipakai semua login, termasuk Fleet manager.
- Hanya membaca dan memberi saran; tidak bisa mengubah data apa pun. Jawaban memakai data yang boleh dilihat oleh login yang bertanya.
- Pertanyaan dan jawaban dicatat dan bisa dilihat Pemilik/Admin di Pengaturan → Tanya Claude, beserta 👍/👎.
- Ada batas pertanyaan per orang per hari dan batas biaya per bulan, diatur Pemilik/Admin di Pengaturan → Tanya Claude. Bila batas tercapai muncul pesan; coba lagi besok atau minta Pemilik menaikkan batasnya.
- "Kurang jelas? Tanya lebih teliti" di bawah jawaban menanyakan ulang ke model yang lebih teliti (dihitung sebagai satu pertanyaan lagi).

## Update 18 Nov 2026 (151)
- Pekerjaan → **Invoice** sekarang terbuka di **Semua invoice** (bukan Belum lunas). Kotak piutang di Dasbor fleet membuka Belum lunas.
- Km: km masuk dan km keluar di pekerjaan langsung menjadi km truk (bukan hanya saat servis ditandai selesai). Bila km yang salah diperbaiki menjadi lebih kecil, km truk ikut kembali. Servis berkala dihitung dari km pekerjaan itu sendiri.
- Servis berkala tanpa paket (mis. "Ganti oli mesin") ikut maju bila servis dari paket dengan nama yang sama selesai; tidak dibuat jadwal kedua.
- Membatalkan invoice tidak lagi menandai pekerjaan yang belum selesai sebagai Selesai, dan invoice terbit ulang memakai jatuh tempo lama.
- Tidak ada lagi biaya core (aki, alternator, starter) di invoice pelanggan.
- Drum: Tandai lunas tidak bisa dicatat dua kali dan tidak bisa lebih dari sisa; drum yang sudah ada pembayarannya hanya bisa diubah Pemilik/Admin dan tidak bisa dihapus. Mengisi "Habis tanggal" langsung memindahkan oli ke drum yang benar. **Cetak tagihan** di halaman Drum terbuka di Bulan lalu; tanpa tanggal judulnya **Rekening drum (bukan tagihan)**, tanpa tanda tangan. Oli lama dan oli invoice dibayar terpisah: Tandai lunas menawarkan "Tagihan oli lama" atau "Semua yang masih terbuka".
- Oli yang dipakai pelanggan yang membayar ke bengkel dari drum milik PT: bengkel yang membayar pemilik drum ("Bengkel (pelanggan yang bayar ke bengkel)" di Tagihan bulanan); Tandai lunas juga bisa untuk utang bengkel itu.
- Tagihan PT terbuka di bulan lalu; bulan yang belum selesai ditandai **SEMENTARA**. Ada Unduh CSV. Tagihan bulanan juga punya Unduh CSV.
- PO yang diterima dua kali di bulan lain atau dengan nota supplier lain menjadi dua baris, masing-masing di bulannya.
- Retur part PO setelah invoice: hanya sisa part (lebih dari yang dipakai invoice) yang keluar dari stok rak. Biaya PO yang diketik setelah invoice ikut ke baris invoice (Laba benar).
- Laporan Laba: part yang dibayar PT langsung tidak dihitung sebagai penjualan bengkel. Laporan Teknisi tidak menghitung jasa yang tidak ditagih. Rekap servis: kolom **PPN** dan **Selisih harga paket** tersendiri, Laba sebelum PPN, CSV sama dengan cetakan.
- Kepatuhan servis: jadwal yang belum pernah dikerjakan tertulis **Belum pernah** (bukan Aman). Truk yang terjual/nonaktif tidak dihitung jatuh tempo. Truk yang sedang di bengkel tertulis "Di bengkel · pekerjaan #…" (tanpa Buat janji).
- Persetujuan menyimpan harganya; bila harga servis naik setelah disetujui, tertulis "Sekarang …: lebih dari yang disetujui".
- Cetakan estimasi tidak lagi mencetak syarat pembayaran bengkel. Login yang tidak bisa melihat harga tidak bisa mencetak invoice/estimasi.
- Cetak PO: PO dibatalkan atau draft diberi cap DIBATALKAN / DRAFT.

