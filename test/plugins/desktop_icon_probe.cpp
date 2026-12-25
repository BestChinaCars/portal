#include "desktop_icon.h"

#include <array>
#include <fstream>
#include <iostream>

namespace {
using Microsoft::WRL::ComPtr;

// Record the unmodified WIC result on this Windows version. Exercise the
// repair even on systems where WIC already honors the legacy mask.
bool CheckLegacyMask(HICON icon) {
  ComPtr<IWICImagingFactory> factory;
  ComPtr<IWICBitmap> original;
  ComPtr<IWICBitmapSource> bgra;
  WICRect corner{0, 0, 1, 1};
  BYTE pixel[4]{};
  if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                              CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory))) ||
      FAILED(factory->CreateBitmapFromHICON(icon, &original)) ||
      FAILED(WICConvertBitmapSource(GUID_WICPixelFormat32bppBGRA,
                                    original.Get(), &bgra)) ||
      FAILED(bgra->CopyPixels(&corner, 4, 4, pixel))) {
    return false;
  }
  std::cout << "Legacy WIC corner alpha before correction = "
            << static_cast<int>(pixel[3]) << '\n';

  constexpr UINT stride = 96 * 4;
  constexpr UINT size = stride * 96;
  std::array<BYTE, size> opaque{};
  for (UINT i = 3; i < size; i += 4) opaque[i] = 255;
  RestoreIconMask(icon, 96, 96, opaque.data());
  return opaque[3] == 0 && opaque[48 * stride + 48 * 4 + 3] == 255;
}
}  // namespace

int wmain(int argc, wchar_t** argv) {
  if (argc < 2 || FAILED(CoInitializeEx(nullptr, COINIT_MULTITHREADED))) return 1;
  const auto png = ApplicationIcon(argv[1], 0);
  bool ok = !png.empty();
  if (argc == 3) {
    HICON icon = nullptr;
    SHDefExtractIconW(argv[1], 0, 0, &icon, nullptr, 96);
    ok = ok && icon && CheckLegacyMask(icon);
    if (icon) DestroyIcon(icon);
  }
  CoUninitialize();
  if (!ok) return 2;
  std::ofstream out("icon.png", std::ios::binary);
  out.write(reinterpret_cast<const char*>(png.data()),
            static_cast<std::streamsize>(png.size()));
  return out ? 0 : 3;
}
