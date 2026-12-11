# Smart Recipe Planner (Sổ Tay Món Ăn)

Ứng dụng Android giúp người dùng quản lý nguyên liệu đang có trong kho, nhận gợi ý món ăn trực tiếp từ AI (streaming), lưu món kèm cách nấu và lập thực đơn tuần với cơ chế trừ/hoàn kho chính xác.

## Trạng thái & kết quả kiểm chứng

- **Kho nguyên liệu & Nhắc hạn**: Quản lý đa lô, đơn vị chuẩn hóa (`g`, `kg`, `ml`, `l`, `quả`, `cái`, ...), lọc hạn dùng và thông báo nhắc hạn cục bộ trên Android (đã kiểm chứng cấp/từ chối quyền và `AlarmManager` trên AVD `Pixel_7`).
- **AI gợi ý món**: Streaming trực tiếp từ Google Gemini API qua Supabase Edge Function `suggest-recipe`, hỗ trợ chọn nguyên liệu kho, khẩu phần, thời gian tối đa, sở thích ăn uống, điều kiện tránh, hủy/thử lại, chặn gọi khi offline, ánh xạ chuẩn hóa nguyên liệu và lưu vào sổ tay.
- **Sổ tay & Thực đơn tuần**: Lưu món thủ công hoặc từ AI, tìm kiếm/yêu thích, xếp lịch tuần theo bữa, kiểm tra đủ/thiếu cho từng bữa, xác nhận đã nấu (trừ kho theo lô ưu tiên hạn gần nhất) và hoàn tác nguyên tử.
- **Tài khoản & Đồng bộ**: Supabase Auth + Row-Level Security (RLS), đồng bộ hai chiều theo cursor, phát hiện và xử lý xung đột giữa nhiều thiết bị, cô lập dữ liệu khi đổi tài khoản.
- **Kiểm thử & Build đã xác minh**:
  - `dart format --output=none --set-exit-if-changed lib test`: 102 tệp đạt chuẩn.
  - `flutter analyze`: không có lỗi/cảnh báo.
  - `flutter test`: 58 test local đạt (cùng các ca live sync & live Gemini AI khi bật biến môi trường kiểm thử).
  - `flutter build apk --debug` và `flutter build apk --release` (fallback signing) thành công; GitHub Actions CI (`.github/workflows/ci.yml`) đã chạy đạt.

## Chức năng chính

| Chức năng | Mô tả |
| --- | --- |
| Tài khoản | Đăng ký, đăng nhập, đăng xuất bằng Supabase Auth; dữ liệu tách biệt theo chủ sở hữu. |
| Quản lý nguyên liệu | Ghi số lượng, đơn vị tương thích và hạn sử dụng; quản lý nhiều lô và thông báo cục bộ trước hạn. |
| AI gợi ý món | Đề xuất món theo nguyên liệu kho, khẩu phần, thời gian, sở thích và thành phần cần tránh; hiển thị stream dần, đối chiếu lại với kho và lưu vào sổ tay. |
| Sổ tay món ăn | Lưu món AI gợi ý hoặc tự thêm thủ công; xem nguyên liệu và các bước nấu, tìm kiếm, chỉnh sửa và yêu thích. |
| Thực đơn tuần | Xếp món theo ngày và bữa; kiểm tra đủ/thiếu cho từng bữa; xác nhận đã nấu để trừ kho và hỗ trợ hoàn tác. |
| Ngoại tuyến và đồng bộ | Dùng dữ liệu local khi mất mạng; hiển thị trạng thái chờ đồng bộ/xung đột trên thanh điều hướng và đồng bộ khi có mạng. |

## Luồng sử dụng

**Nhập nguyên liệu → AI gợi ý → Lưu món kèm cách nấu → Xếp thực đơn → Kiểm tra nguyên liệu của bữa → Nấu và cập nhật kho.**

Người dùng cũng có thể tự thêm món và lập thực đơn hoàn toàn offline. Việc kiểm tra nguyên liệu áp dụng cho một bữa tại thời điểm xem; kho chỉ được trừ sau khi xác nhận đã nấu.

## Công nghệ sử dụng

| Thành phần | Công nghệ |
| --- | --- |
| Ứng dụng Android | Flutter `3.47.7` / Dart `3.13.5` |
| Quản lý trạng thái & Điều hướng | `flutter_riverpod`, `go_router` |
| Giao diện | Material 3, Light Mode / Dark Mode |
| Kiến trúc | Clean Architecture (`domain`, `data`, `presentation`) |
| Cơ sở dữ liệu local | Drift / SQLite (kèm Outbox cục bộ) |
| Cloud & Xác thực | Supabase Auth, PostgreSQL, Row-Level Security, RPC nguyên tử |
| Tích hợp AI | Supabase Edge Function (`suggest-recipe`) + Google Gemini streaming API |
| Nhắc hạn sử dụng | `flutter_local_notifications` + `timezone` (`compileSdk = 37`) |
| CI/CD | GitHub Actions (`.github/workflows/ci.yml`, `.github/workflows/release-android.yml`) & Fastlane |

## Kiến trúc

Giao diện truy cập nghiệp vụ qua controller/repository. Dữ liệu cá nhân được đọc từ Drift/SQLite local và ghi kèm outbox trong một giao dịch nguyên tử trước khi đồng bộ lên Supabase. Các yêu cầu AI đi qua Supabase Edge Function có xác thực JWT để bảo vệ khóa `GEMINI_API_KEY` phía máy chủ và chuyển tiếp sự kiện SSE về ứng dụng.

## Cài đặt và cấu hình

### 1. Yêu cầu môi trường local

- Flutter `3.47.7` (Dart `3.13.5`)
- JDK 17+ (đã kiểm chứng với JDK 21)
- Android SDK với platform API 37 (do `flutter_local_notifications` yêu cầu `compileSdk = 37`)
- Thiết bị Android thật hoặc AVD (ví dụ `Pixel_7`)

Chạy kiểm tra và khởi chạy bản debug local:

```powershell
flutter pub get
dart run build_runner build --delete-conflicting-outputs
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
flutter devices
flutter run -d emulator-5554
```

### 2. Cấu hình Supabase & AI (Cloud)

1. Tạo tệp `.env.supabase.json` ở thư mục gốc (đã được `.gitignore` bỏ qua, không commit):

```json
{
  "SUPABASE_URL": "https://<project-ref>.supabase.co",
  "SUPABASE_ANON_KEY": "<publishable-or-anon-key>"
}
```

2. Áp lần lượt các SQL migrations trong `supabase/migrations/` lên project Supabase (SQL Editor hoặc Supabase CLI):
   - `202612100001_initial_schema.sql` .. `202612100005_unit_aware_cooking_rpcs.sql`
3. Deploy Edge Function `supabase/functions/suggest-recipe/index.ts` với tên `suggest-recipe` và cấu hình Edge Function Secrets trên Supabase Dashboard:
   - `GEMINI_API_KEY`: khóa Gemini API của bạn
   - `GEMINI_MODEL` (tùy chọn, mặc định trên Edge Function hoặc đặt `gemini-3.1-flash-lite`)
4. Chạy app kết nối cloud thật:

```powershell
flutter run -d emulator-5554 --dart-define-from-file=.env.supabase.json
```

### 3. Kiểm thử live với Supabase (tùy chọn, dùng project test)

```powershell
flutter test test/features/sync/supabase_live_sync_test.dart --dart-define-from-file=.env.supabase.json --dart-define=RUN_SUPABASE_LIVE_SYNC_TESTS=true
flutter test test/features/ai_suggestions/suggest_recipe_live_test.dart --dart-define-from-file=.env.supabase.json --dart-define=RUN_SUPABASE_LIVE_AI_TESTS=true
```

### 4. Build Android & Fastlane CI/CD

- Build APK debug: `flutter build apk --debug` (`build/app/outputs/flutter-apk/app-debug.apk`).
- Build APK release local (dùng `android/key.properties` hoặc fallback debug nếu chưa có keystore): `flutter build apk --release`.
- Quy trình ký bản phát hành thật trên GitHub Actions (`.github/workflows/release-android.yml`) sử dụng Fastlane (`android/fastlane/Fastfile`) và yêu cầu cấu hình các GitHub Secrets:
  - `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`
  - `SUPABASE_URL`, `SUPABASE_ANON_KEY` (tùy chọn để nhúng `--dart-define` vào bản release)

## Hướng dẫn demo luồng chính

1. Mở ứng dụng, đăng ký hoặc đăng nhập bằng tài khoản Supabase.
2. Vào tab **Kho**, thêm `6 quả` Trứng và `3 quả` Cà chua (có thể chọn hạn sử dụng để kiểm tra phân loại sắp hết hạn và thông báo nhắc hạn).
3. Chuyển sang tab **AI**, chọn nguyên liệu từ kho, đặt `2 người`, `20 phút`, có thể nhập sở thích/thành phần cần tránh rồi bấm **Gợi ý món ăn** để xem nội dung stream xuất hiện dần.
4. Kiểm tra phần có sẵn / cần bổ sung đối chiếu với kho, chỉnh sửa định lượng nếu cần và bấm **Lưu vào sổ tay**.
5. Vào tab **Thực đơn**, thêm món vừa lưu vào một bữa trong tuần, kiểm tra trạng thái đủ/thiếu nguyên liệu.
6. Bấm **Đã nấu** và xác nhận lượng thực tế để trừ kho, sau đó kiểm tra lại tồn kho (hoặc thử **Hoàn tác** để trả lại đúng lô và lượng đã trừ).
7. Tắt mạng để thao tác offline (xem công thức, sửa kho, đánh dấu nấu), rồi bật lại mạng để đồng bộ lên Supabase.

## Giới hạn hiện tại

- Bản phát hành đầu chỉ hỗ trợ **Android** (chưa kiểm thử/phát hành iOS).
- Nhập nguyên liệu bằng tay; chưa bao gồm danh sách mua sắm tự động, camera nhận dạng thực phẩm, phân tích dinh dưỡng chuyên sâu hoặc đặt giao đồ ăn.
- Tạo gợi ý AI mới yêu cầu có kết nối mạng (không sinh gợi ý AI mới khi offline).
- Quy trình ký bản phát hành thật qua Fastlane (`release-android.yml`) cần được cấp keystore và GitHub Secrets trước khi xuất bản APK/AAB ký chính thức.
