# Đưa XePro lên GitHub và build .deb (không cần Mac)

## Bước 1 — Tạo repo

1. Đăng nhập GitHub → **New repository**.
2. Tên repo: `XePro`. Chọn **Private** (khuyên dùng) hoặc Public đều build được.
3. **Không** tick "Add a README file". Bấm **Create repository**.

## Bước 2 — Đẩy mã nguồn lên

Giải nén `XePro-github-repo.zip`, mở terminal/CMD trong thư mục vừa giải nén
(thư mục có file `Makefile`), rồi chạy:

```sh
git init -b main
git add .
git commit -m "XePro 0.2.0 MVP"
git remote add origin https://github.com/<ten-github-cua-ban>/XePro.git
git push -u origin main
```

> Lưu ý: đừng kéo-thả thư mục lên giao diện web GitHub, vì thư mục ẩn
> `.github` (chứa workflow build) dễ bị bỏ sót. Dùng lệnh git ở trên hoặc
> GitHub Desktop để chắc chắn đủ file.

## Bước 3 — Build

1. Vào repo → tab **Actions**. Nếu GitHub hỏi bật Actions, bấm **Enable**.
2. Chọn **Build XePro (rootless)** → **Run workflow** → **Run workflow**.
   (Đẩy code lên nhánh `main` cũng tự chạy build.)
3. Chờ dấu tích xanh. Mở lần chạy đó, kéo xuống mục **Artifacts**,
   tải **XePro-rootless**, giải nén lấy file
   `com.xepro.carplay_0.2.0_iphoneos-arm64.deb`.

## Bước 4 — Cài thử

Xem `HUONG-DAN-CAI-DOPAMINE.md`.

## Nếu build lỗi (dấu X đỏ)

Mở lần chạy lỗi → bước bị đỏ → chụp màn hình log hoặc copy đoạn lỗi gửi lại
để sửa. Nếu repo Public, chỉ cần gửi link repo + link lần chạy Actions.
