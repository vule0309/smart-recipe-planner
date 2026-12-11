# Smart Recipe Planner

Ứng dụng di động giúp người dùng quản lý nguyên liệu đang có, nhận gợi ý món ăn từ AI, lưu món kèm cách nấu và sắp xếp thực đơn tuần.

**Trạng thái hiện tại** — Bản Android đã có kho nguyên liệu, sổ tay món ăn và thực đơn tuần lưu trên thiết bị bằng Drift/SQLite. Người dùng có thể xếp món vào bữa, kiểm tra nguyên liệu, xác nhận đã nấu để trừ kho và hoàn tác. Đăng nhập và đồng bộ theo tài khoản đã được kiểm thử trên project Supabase test. App có thể nhận gợi ý món dần từ Gemini qua Supabase, đối chiếu với kho và lưu món vào sổ tay. Android hỗ trợ thông báo nhắc hạn, còn thanh điều hướng hiển thị thay đổi chờ đồng bộ và xung đột.

## Chức năng chính

| Chức năng | Mô tả |
| --- | --- |
| Tài khoản | Đăng ký, đăng nhập và quản lý dữ liệu riêng theo người dùng. |
| Quản lý nguyên liệu | Ghi số lượng, đơn vị và hạn sử dụng; quản lý nhiều lô và nhắc nguyên liệu sắp hết hạn. |
| AI gợi ý món | Đề xuất món theo nguyên liệu, khẩu phần, thời gian và yêu cầu ăn uống; hiển thị phản hồi dần bằng streaming. |
| Sổ tay món ăn | Lưu món AI gợi ý hoặc tự thêm món; xem nguyên liệu và cách nấu, tìm kiếm, chỉnh sửa và đánh dấu yêu thích. |
| Thực đơn tuần | Xếp món theo ngày và bữa; kiểm tra nguyên liệu đủ/thiếu cho từng bữa; xác nhận đã nấu để cập nhật kho và hỗ trợ hoàn tác. |
| Ngoại tuyến và đồng bộ | Sử dụng dữ liệu đã lưu khi mất mạng và đồng bộ khi kết nối lại. Tạo gợi ý AI mới cần có mạng. |

## Luồng sử dụng

**Nhập nguyên liệu → AI gợi ý → Lưu món kèm cách nấu → Xếp thực đơn → Kiểm tra nguyên liệu của bữa → Nấu và cập nhật kho.**

Người dùng cũng có thể tự thêm món và lập thực đơn mà không cần gọi AI. Việc kiểm tra nguyên liệu áp dụng cho một bữa tại thời điểm xem; nguyên liệu chỉ được trừ sau khi xác nhận đã nấu.

## Công nghệ dự kiến

| Thành phần | Công nghệ |
| --- | --- |
| Ứng dụng Android | Flutter / Dart |
| Giao diện | Material 3, Light Mode / Dark Mode |
| Kiến trúc | Clean Architecture: Domain, Data, Presentation |
| Cơ sở dữ liệu trên thiết bị | Drift / SQLite |
| Tài khoản và dữ liệu cloud | Supabase Auth, PostgreSQL, Row-Level Security |
| Tích hợp AI | Supabase Edge Functions gọi LLM API hỗ trợ streaming |
| Nhắc hạn sử dụng | Thông báo cục bộ |
| CI/CD | Pipeline kiểm tra/build và Fastlane ký APK/AAB |

## Kiến trúc dự kiến

Giao diện truy cập nghiệp vụ qua use case và repository. Dữ liệu cá nhân được lưu trên thiết bị trước, sau đó đồng bộ với Supabase. Yêu cầu AI đi qua Edge Function phía máy chủ để bảo vệ khóa API và chuyển tiếp phản hồi streaming về ứng dụng.

## Cài đặt và chạy

Môi trường đã dùng để kiểm tra gồm Flutter 3.47.7 (Dart 3.13.5), JDK 21 và Android SDK với platform API 37. Khởi động máy ảo Android hoặc kết nối thiết bị Android, rồi chạy các lệnh sau tại thư mục dự án.

```powershell
flutter pub get
dart run build_runner build
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
flutter devices
flutter run -d emulator-5554
```

Thay `emulator-5554` bằng mã thiết bị Android hiển thị trong `flutter devices` nếu dùng thiết bị khác. Để tạo APK debug, chạy `flutter build apk --debug`. Tệp đầu ra nằm tại `build/app/outputs/flutter-apk/app-debug.apk`.

Để thử đăng nhập và gợi ý AI, thêm `--dart-define-from-file=.env.supabase.json` vào lệnh `flutter run`. Tệp local cần hai trường `SUPABASE_URL` và `SUPABASE_ANON_KEY` (publishable key). Project Supabase cần Edge Function `suggest-recipe` với `GEMINI_API_KEY` được lưu trong Edge Function Secrets.

Các ca đồng bộ với Supabase thật tạo tài khoản và dữ liệu thử nghiệm. Chạy chúng trên project dành cho kiểm thử với Project URL và publishable key lưu trong `.env.supabase.json` local.

```powershell
flutter test test/features/sync/supabase_live_sync_test.dart --dart-define-from-file=.env.supabase.json --dart-define=RUN_SUPABASE_LIVE_SYNC_TESTS=true
```

## Phạm vi phiên bản đầu

Nhập nguyên liệu bằng tay và phát hành cho Android. Chưa bao gồm danh sách mua sắm, nhận dạng thực phẩm qua camera, phân tích dinh dưỡng chuyên sâu hoặc giao đồ ăn.
