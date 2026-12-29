# XePro — Nguồn Sileo

Nguồn Sileo chính thức của **XePro**, tweak CarPlay cho iPhone jailbreak rootless
(Dopamine), hỗ trợ iOS 15–18: App Bridge đưa app thường lên lưới CarPlay và
bong bóng tốc độ GPS kéo thả.

## Thêm vào Sileo

Link nguồn:

```
https://namkhanh030205-svg.github.io/XePro-Sileo/
```

Trong Sileo: **Sources → +** → dán link trên → **Add Source**. Sau đó vào nguồn
**XePro**, cài gói **XePro**, bấm **Restart SpringBoard**, rồi mở
**Cài đặt → XePro** để cấu hình.

## Cấu trúc repo

- `tweak/` — mã nguồn tweak XePro (Theos, rootless).
- `debs/` — file `.deb` đã publish.
- `Packages`, `Packages.gz`, `Packages.bz2`, `Release` — chỉ mục APT cho Sileo,
  do `build-repo.sh` tạo tự động.
- `depictions/xepro.json` — trang mô tả gói trong Sileo.
- `index.html` — trang giới thiệu có nút "Thêm vào Sileo".
- `.github/workflows/build-and-publish.yml` — tự build và publish.

## Thiết lập một lần

1. **Bật GitHub Pages:** repo → **Settings → Pages** → mục *Build and deployment*
   chọn **Deploy from a branch**, nhánh **main**, thư mục **/ (root)** → **Save**.
   Sau ít phút, nguồn sẽ chạy tại link ở trên.
2. **Thêm workflow:** tạo file `.github/workflows/build-and-publish.yml` qua giao
   diện web GitHub (nội dung do Muse cung cấp) và commit. Commit này sẽ kích
   hoạt lần build + publish đầu tiên.

## Quy trình cập nhật

Mỗi khi mã trong `tweak/` thay đổi trên nhánh `main`, GitHub Actions tự build
file `.deb` rootless, thay file trong `debs/`, chạy `build-repo.sh` để tạo lại
chỉ mục và commit ngược vào repo. Người dùng chỉ cần mở Sileo, kéo để làm mới
nguồn và bấm cập nhật XePro.
