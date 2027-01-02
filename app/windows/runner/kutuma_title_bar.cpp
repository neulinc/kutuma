#include "kutuma_title_bar.h"

#define SECURITY_WIN32
#include <dwmapi.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <memory>
#include <string>

#include <security.h>

#include "utils.h"

namespace {

// Values of DWMWINDOWATTRIBUTE, spelled out for older Windows SDKs.
constexpr DWORD kUseImmersiveDarkMode = 20;
constexpr DWORD kCaptionColor = 35;
constexpr DWORD kTextColor = 36;

// Reads an ARGB integer and converts it to a COLORREF.
bool ReadColor(const flutter::EncodableMap& map, const char* key,
               COLORREF* color) {
  auto entry = map.find(flutter::EncodableValue(key));
  if (entry == map.end() ||
      !(std::holds_alternative<int32_t>(entry->second) ||
        std::holds_alternative<int64_t>(entry->second))) {
    return false;
  }
  const int64_t argb = entry->second.LongValue();
  *color = RGB((argb >> 16) & 0xFF, (argb >> 8) & 0xFF, argb & 0xFF);
  return true;
}

}  // namespace

void RegisterTitleBarChannel(flutter::BinaryMessenger* messenger, HWND window) {
  static std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      channel;
  channel =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "com.neulinc.kutuma/titlebar",
          &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler([window](const auto& call, auto result) {
    // Windows "Animation effects", which Flutter does not report.
    if (call.method_name() == "animationsEnabled") {
      BOOL enabled = TRUE;
      SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &enabled, 0);
      result->Success(flutter::EncodableValue(enabled != FALSE));
      return;
    }
    // "DOMAIN\user" or "PC\user", for receipts.
    if (call.method_name() == "accountName") {
      wchar_t name[513] = {};
      ULONG size = 513;
      if (GetUserNameExW(NameSamCompatible, name, &size)) {
        // Utf8FromUtf16 keeps the terminating zero, which must not become part of the name.
        result->Success(flutter::EncodableValue(
            std::string(Utf8FromUtf16(name).c_str())));
      } else {
        result->Success();
      }
      return;
    }
    const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
    if (call.method_name() != "setColors" || !args) {
      result->NotImplemented();
      return;
    }
    COLORREF background;
    COLORREF text;
    if (!ReadColor(*args, "background", &background) ||
        !ReadColor(*args, "text", &text)) {
      result->Error("bad_args", "Missing colors");
      return;
    }
    auto dark_entry = args->find(flutter::EncodableValue("dark"));
    BOOL dark = dark_entry != args->end() &&
                std::holds_alternative<bool>(dark_entry->second) &&
                std::get<bool>(dark_entry->second);
    // Unsupported attributes are ignored by Windows 10.
    DwmSetWindowAttribute(window, kUseImmersiveDarkMode, &dark, sizeof(dark));
    DwmSetWindowAttribute(window, kCaptionColor, &background,
                          sizeof(background));
    DwmSetWindowAttribute(window, kTextColor, &text, sizeof(text));
    result->Success();
  });
}
