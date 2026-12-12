# Smart Recipe Planner — Sổ Tay Món Ăn

Ứng dụng Android viết bằng **Flutter** giúp quản lý nguyên liệu theo từng lô và hạn sử dụng, nhận gợi ý món ăn trực tiếp từ **AI (streaming)** dựa trên nguyên liệu đang có, lưu công thức vào sổ tay cá nhân và lập thực đơn tuần/tháng với cơ chế kiểm tra đủ/thiếu, trừ kho và hoàn tác nguyên tử — hoạt động mượt cả khi **ngoại tuyến (offline-first)** và đồng bộ đa thiết bị qua **Supabase**.

---

## Mục lục

- [Tính năng chính](#tính-năng-chính)
- [Công nghệ & Kiến trúc](#công-nghệ--kiến-trúc)
- [Cấu trúc thư mục](#cấu-trúc-thư-mục)
- [Yêu cầu môi trường](#yêu-cầu-môi-trường)
- [Hướng dẫn cài đặt & chạy](#hướng-dẫn-cài-đặt--chạy)
- [Hướng dẫn sử dụng sau khi cài đặt](#hướng-dẫn-sử-dụng-sau-khi-cài-đặt)
- [Kiểm thử & Build Android](#kiểm-thử--build-android)
- [Giới hạn hiện tại](#giới-hạn-hiện-tại)

---

## Tính năng chính

| Nhóm chức năng | Chi tiết |
| --- | --- |
| **Tài khoản & Cô lập dữ liệu** | Đăng ký, đăng nhập, đăng xuất qua Supabase Auth; bảo vệ dữ liệu theo tài khoản với Row-Level Security (RLS); giữ riêng dữ liệu chưa đồng bộ khi đăng xuất hoặc đổi tài khoản. |
| **Kho nguyên liệu & Nhắc hạn** | Quản lý nhiều lô trên cùng một nguyên liệu với đơn vị chuẩn (`g`, `kg`, `ml`, `l`, `quả`, `cái`, `muỗng cà phê`, ...), bộ chọn nguyên liệu có tìm kiếm nhanh tiếng Việt (hỗ trợ không dấu), lọc sắp hết hạn/đã hết hạn/chưa rõ hạn và thông báo nhắc hạn cục bộ trên Android. |
| **AI gợi ý món ăn (Streaming)** | Chọn nguyên liệu có sẵn từ kho, số người ăn, thời gian nấu tối đa, sở thích ăn uống và thành phần cần tránh; nhận kết quả stream trực tiếp từ Google Gemini qua Supabase Edge Function, đối chiếu phần có sẵn / cần bổ sung theo kho thực tế và lưu thành công thức hoàn chỉnh. |
| **Sổ tay món ăn** | Lưu món từ AI hoặc tự thêm thủ công kèm nguyên liệu, định lượng và các bước chế biến; tìm kiếm theo tên món hoặc nguyên liệu, đánh dấu yêu thích, chỉnh sửa và xóa. |
| **Thực đơn tuần & tháng** | Xem theo dải tuần (`T2`–`CN`) hoặc mở rộng lưới lịch tháng để lướt qua các tháng/năm cũ–mới và nhảy nhanh đến bất kỳ ngày nào; thêm nhiều món vào bữa Sáng/Trưa/Tối, kiểm tra đủ/thiếu cho từng bữa, xác nhận **Nấu** để trừ kho theo lô hết hạn gần nhất (FEFO) và **Hoàn tác** trả đúng lô/lượng đã trừ. |
| **Ngoại tuyến & Đồng bộ** | Đọc/ghi tức thì vào SQLite/Drift local kèm hàng đợi outbox; tự đồng bộ khi có mạng trở lại, phát hiện và cho phép đối soát khi phát sinh xung đột tồn kho giữa nhiều thiết bị. |

---

## Công nghệ & Kiến trúc

| Thành phần | Công nghệ sử dụng |
| --- | --- |
| Framework & Ngôn ngữ | Flutter `3.47.7` / Dart `3.13.5` (Material 3, Light & Dark Mode) |
| Kiến trúc | Feature-first Clean Architecture (`Domain` thuần Dart – `Data` – `Presentation`) |
| State Management & Routing | `flutter_riverpod`, `go_router` |
| Lưu trữ cục bộ (Offline-first) | `drift` (SQLite) + `shared_preferences` |
| Backend, Auth & Sync | Supabase Auth, PostgreSQL, RLS, Atomic RPCs |
| AI Streaming Backend | Supabase Edge Function (`suggest-recipe`) + Google Gemini API (SSE) |
| Thông báo cục bộ | `flutter_local_notifications` + `timezone` (`compileSdk = 37`) |
| CI/CD & Phát hành | GitHub Actions (`.github/workflows/ci.yml`, `release-android.yml`) & Fastlane |

### Luồng dữ liệu tổng quát

- **Nghiệp vụ local & Đồng bộ**: Màn hình gọi Controller/Repository → đọc/ghi trực tiếp vào Drift/SQLite và ghi nhận thao tác vào bảng Outbox trong cùng một transaction → tự động đồng bộ hai chiều (idempotent push/pull theo cursor) với Supabase khi có kết nối mạng.
- **AI gợi ý món**: Ứng dụng gửi request kèm JWT tới Edge Function `suggest-recipe` → Edge Function giữ khóa `GEMINI_API_KEY` phía server, gọi Gemini streaming API và chuyển tiếp các sự kiện SSE (`progress`, `delta`, `result`, `done`, `error`) về app.

---

## Cấu trúc thư mục

```text
smart-recipe-planner/
├── lib/
│   ├── app/                        # Khởi động app, theme Light/Dark, router, thanh điều hướng
│   ├── core/                       # Database Drift, ownership, network checker, định lượng/đơn vị, widget dùng chung
│   └── features/
│       ├── auth/                   # Đăng nhập, đăng ký, quản lý phiên Supabase
│       ├── pantry/                 # Quản lý nguyên liệu, nhiều lô, lọc hạn sử dụng
│       ├── ai_suggestions/         # Form gợi ý AI, đọc SSE stream, đối chiếu kho & lưu món
│       ├── recipes/                # Sổ tay món ăn, tìm kiếm, yêu thích
│       ├── meal_plans/             # Thực đơn tuần/tháng, kiểm tra nguyên liệu bữa, nấu/hoàn tác
│       ├── notifications/          # Lên lịch thông báo nhắc hạn cục bộ trên Android
│       ├── sync/                   # Outbox, gateway đồng bộ & màn hình xử lý xung đột
│       └── settings/               # Tài khoản, trạng thái kết nối, theme, số ngày nhắc hạn
├── supabase/
│   ├── migrations/                 # 5 file SQL migration (schema, RLS, triggers, RPCs)
│   └── functions/suggest-recipe/   # Edge Function proxy streaming tới Gemini API
├── test/                           # Unit tests, widget tests và live integration tests
├── android/                        # Cấu hình Android & Fastlane release
└── .github/workflows/              # Pipeline CI và build/ký APK/AAB
```

---

## Yêu cầu môi trường

- **Flutter**: `3.47.7` (kênh `stable`, Dart `3.13.5`)
- **Java**: JDK 17 trở lên (đã kiểm chứng với OpenJDK 21)
- **Android SDK**: có platform API `37` (do `flutter_local_notifications` yêu cầu `compileSdk = 37`)
- **Thiết bị chạy**: máy Android thật (bật USB Debugging) hoặc Android Emulator (ví dụ `Pixel_7`)
- *(Tùy chọn, nếu muốn bật Auth/Sync/AI thật)*: một project **Supabase** và khóa **Google Gemini API**

---

## Hướng dẫn cài đặt & chạy

### Bước 1: Clone repository và sinh mã Drift

```powershell
git clone https://github.com/vule0309/smart-recipe-planner.git
cd smart-recipe-planner
flutter pub get
dart run build_runner build --delete-conflicting-outputs
```

### Bước 2: Chạy thử ở chế độ Local / Offline (không cần cấu hình cloud)

1. Mở sẵn máy ảo Android hoặc cắm điện thoại Android:
   ```powershell
   flutter emulators --launch Pixel_7
   flutter devices
   ```
2. Chạy ứng dụng (thay `emulator-5554` bằng ID thiết bị từ `flutter devices`):
   ```powershell
   flutter run -d emulator-5554
   ```

> **Lưu ý**: ở chế độ debug local không truyền cấu hình Supabase, app sử dụng owner fixture nội bộ để bạn trải nghiệm toàn bộ tính năng Kho, Sổ tay và Thực đơn offline (không đồng bộ cloud và không gọi AI thật).

### Bước 3: Cấu hình Supabase & AI thật (tùy chọn, khuyến nghị)

1. **Tạo file cấu hình môi trường local** `.env.supabase.json` ở thư mục gốc dự án *(tệp này đã được `.gitignore` bỏ qua, tuyệt đối không commit)*:
   ```json
   {
     "SUPABASE_URL": "https://<project-ref>.supabase.co",
     "SUPABASE_ANON_KEY": "<supabase-anon-or-publishable-key>"
   }
   ```
2. **Áp SQL migrations lên Supabase** (trong SQL Editor trên Supabase Dashboard hoặc qua Supabase CLI), chạy lần lượt 5 file trong `supabase/migrations/`:
   1. `202612100001_initial_schema_rls.sql`
   2. `202612100002_grant_data_api_roles.sql`
   3. `202612100003_sync_updated_at_triggers.sql`
   4. `202612100004_atomic_cooking_sync_rpcs.sql`
   5. `202612100005_unit_aware_cooking_rpcs.sql`
3. **Deploy Edge Function AI**:
   - Deploy `supabase/functions/suggest-recipe/index.ts` với tên hàm `suggest-recipe`.
   - Thiết lập Edge Function Secrets trên Supabase Dashboard (hoặc `supabase secrets set`):
     - `GEMINI_API_KEY`: API key Google Gemini của bạn (chỉ lưu phía server, không đưa vào app Flutter).
     - `GEMINI_MODEL` *(tùy chọn)*: tên model Gemini muốn dùng (ví dụ `gemini-3.5-flash-lite` hoặc `gemini-3.1-flash-lite`).
     - `AI_RATE_LIMIT_PER_MIN` *(tùy chọn)*: giới hạn số lượt gọi AI mỗi phút/người dùng (mặc định `10`).
4. **Chạy app kết nối cloud thật**:
   ```powershell
   flutter run -d emulator-5554 --dart-define-from-file=.env.supabase.json
   ```

---

## Hướng dẫn sử dụng sau khi cài đặt

Sau khi mở app và đăng nhập (khi chạy với Supabase), bạn có thể thao tác theo đúng luồng hằng ngày qua 5 tab ở thanh điều hướng dưới:

1. **Tab `Kho` — Nhập & theo dõi nguyên liệu**
   - Bấm **`+ Thêm lô`** để chọn nguyên liệu (có thể tìm nhanh không dấu trong danh sách hoặc bấm `+` để tạo nguyên liệu mới), nhập số lượng, đơn vị tương thích và hạn sử dụng.
   - Dùng các chip lọc (`Tất cả`, `Sắp hết hạn`, `Đã hết hạn`, `Chưa rõ hạn`) để ưu tiên dùng nguyên liệu sắp hỏng trước.
2. **Tab `AI` — Gợi ý món ăn từ nguyên liệu đang có**
   - Chọn các nguyên liệu muốn dùng trong kho, chỉnh số người ăn, thời gian nấu tối đa, sở thích ăn uống (ví dụ *"Món chay"*, *"Ít dầu mỡ"*) và nguyên liệu cần tránh (ví dụ *"thịt"*, *"cá"*).
   - Bấm **`Gợi ý món ăn`** để xem nội dung món xuất hiện theo thời gian thực. Kiểm tra phần nguyên liệu có sẵn / cần bổ sung (app tự đối chiếu lại với kho), chỉnh sửa định lượng nếu muốn rồi bấm **`Lưu vào sổ tay`**.
3. **Tab `Sổ tay` — Quản lý công thức nấu ăn**
   - Xem toàn bộ món đã lưu từ AI hoặc tự bấm **`Thêm món`** để tạo công thức thủ công.
   - Tìm kiếm nhanh theo tên món hoặc nguyên liệu, đánh dấu yêu thích, xem chi tiết công thức, chỉnh sửa hoặc xóa món.
4. **Tab `Thực đơn` — Lập lịch ăn, kiểm tra kho & trừ kho khi nấu**
   - Xem theo tuần (`T2`–`CN`) hoặc chạm vào **`Tháng ..., ... ▾`** để mở rộng **Lịch tháng** xem lui/tới các tháng cũ–mới; dùng nút lịch cạnh **`Hôm nay`** trên thanh tiêu đề để nhảy nhanh đến bất kỳ ngày nào.
   - Bấm **`+ Thêm món`** vào **Bữa Sáng / Bữa Trưa / Bữa Tối**, chỉnh khẩu phần khi cần.
   - Bấm **`Kiểm tra nguyên liệu`** trong từng bữa để biết nguyên liệu đã đủ hay còn thiếu bao nhiêu so với kho còn hạn hiện tại.
   - Khi nấu xong món nào, bấm **`Nấu`**, xác nhận hoặc điều chỉnh lượng thực tế rồi bấm **`Xác nhận đã nấu`** để tự động trừ kho theo lô hết hạn gần nhất; trạng thái món chuyển sang **`Đã nấu`** (có thể bấm **`Hoàn tác`** nếu cần trả lại đúng lô và lượng đã trừ).
5. **Tab `Thiết lập` & Dùng ngoại tuyến**
   - Bật/tắt chế độ Sáng / Tối / Theo hệ thống, cấu hình số ngày nhắc trước hạn sử dụng và kiểm tra trạng thái kết nối tài khoản.
   - Khi mất mạng, mọi thao tác xem kho, xem công thức, thêm món, ghi nhận nấu và hoàn tác vẫn hoạt động bình thường trên máy và sẽ tự đồng bộ khi có mạng trở lại.

---

## Kiểm thử & Build Android

### Kiểm thử mã nguồn local

```powershell
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test --reporter expanded
```

> Kết quả kiểm chứng gần nhất: `106` tệp đạt chuẩn format, `flutter analyze` không có cảnh báo/lỗi, **68** unit & widget tests local đạt (`All tests passed!`, 6 ca live Supabase/Gemini được bỏ qua theo cấu hình mặc định).

### Kiểm thử live với Supabase & Gemini (tùy chọn, dùng project test)

```powershell
flutter test test/features/sync/supabase_live_sync_test.dart --dart-define-from-file=.env.supabase.json --dart-define=RUN_SUPABASE_LIVE_SYNC_TESTS=true
flutter test test/features/ai_suggestions/suggest_recipe_live_test.dart --dart-define-from-file=.env.supabase.json --dart-define=RUN_SUPABASE_LIVE_AI_TESTS=true
```

### Build APK / AAB

- **APK debug**:
  ```powershell
  flutter build apk --debug
  ```
  Xuất ra tại `build/app/outputs/flutter-apk/app-debug.apk`.
- **APK release local** *(dùng `android/key.properties` hoặc fallback debug nếu chưa có keystore; thêm `--dart-define-from-file=.env.supabase.json` nếu muốn kết nối Supabase & AI)*:
  ```powershell
  flutter build apk --release --dart-define-from-file=.env.supabase.json
  ```
- **CI/CD & Fastlane**:
  - `.github/workflows/ci.yml`: tự động kiểm tra `dart format`, `flutter analyze`, `flutter test` và build debug APK.
  - `.github/workflows/release-android.yml` + `android/fastlane/Fastfile`: build và ký phát hành `app-release.apk` / `app-release.aab` khi cấu hình đầy đủ GitHub Secrets (`ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`, cùng `SUPABASE_URL` và `SUPABASE_ANON_KEY`).

---

## Giới hạn hiện tại

- Bản phát hành hiện tập trung cho nền tảng **Android** (chưa kiểm thử/phát hành iOS).
- Nguyên liệu nhập thủ công; không có tính năng danh sách mua sắm, camera nhận dạng thực phẩm, phân tích dinh dưỡng chuyên sâu hay đặt giao đồ ăn.
- Sinh gợi ý AI mới yêu cầu có kết nối mạng (không tạo gợi ý AI mới khi offline).
- Đồng bộ tự động chạy khi ứng dụng đang mở, quay lại foreground hoặc có mạng trở lại; chưa triển khai background worker khi ứng dụng bị đóng hoàn toàn.
