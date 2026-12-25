#ifndef RUNNER_DESKTOP_ICON_H_
#define RUNNER_DESKTOP_ICON_H_

#include <windows.h>
#include <shlobj.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <algorithm>
#include <cstdint>
#include <string>
#include <vector>

// Only correct an opaque WIC result if the actual HICON leaves both a black
// and a white background untouched. DI_NORMAL respects the native AND mask
// for legacy icons and ignores it for alpha-blended icons.
inline void RestoreIconMask(HICON icon, UINT width, UINT height,
                            BYTE* pixels) {
  const UINT count = width * height;
  for (UINT i = 0; i < count; ++i) {
    if (pixels[4 * i + 3] != 255) return;
  }

  BITMAPINFO info{};
  info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  info.bmiHeader.biWidth = static_cast<LONG>(width);
  info.bmiHeader.biHeight = -2 * static_cast<LONG>(height);  // top-down
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  HDC dc = CreateCompatibleDC(nullptr);
  if (!dc) return;
  void* bits = nullptr;
  HBITMAP surface =
      CreateDIBSection(dc, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
  HGDIOBJ previous = surface ? SelectObject(dc, surface) : nullptr;
  if (previous) {
    auto* black = static_cast<DWORD*>(bits);
    auto* white = black + count;
    std::fill_n(black, count, 0xff000000u);
    std::fill_n(white, count, 0xffffffffu);
    const int w = static_cast<int>(width);
    const int h = static_cast<int>(height);
    if (DrawIconEx(dc, 0, 0, icon, w, h, 0, nullptr, DI_NORMAL) &&
        DrawIconEx(dc, 0, h, icon, w, h, 0, nullptr, DI_NORMAL) &&
        GdiFlush()) {
      for (UINT i = 0; i < count; ++i) {
        if ((black[i] & 0xffffff) == 0 && (white[i] & 0xffffff) == 0xffffff) {
          pixels[4 * i + 3] = 0;
        }
      }
    }
    SelectObject(dc, previous);
  }
  if (surface) DeleteObject(surface);
  DeleteDC(dc);
}

// Called on a COM-initialized worker. Never launch the registered application.
inline std::vector<uint8_t> ApplicationIcon(const std::wstring& path, int index) {
  using Microsoft::WRL::ComPtr;
  if (path.size() < 4 || path[1] != L':' ||
      (path[2] != L'\\' && path[2] != L'/')) {
    return {};
  }
  const wchar_t root[] = {path[0], L':', L'\\', 0};
  if (GetDriveTypeW(root) == DRIVE_REMOTE) return {};

  ComPtr<IWICImagingFactory> factory;
  if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                              CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory)))) {
    return {};
  }
  constexpr UINT size = 96;
  HICON icon = nullptr;
  SHDefExtractIconW(path.c_str(), index, 0, &icon, nullptr, size);
  if (!icon && index != 0) {
    SHDefExtractIconW(path.c_str(), 0, 0, &icon, nullptr, size);
  }
  if (!icon) return {};
  ComPtr<IWICBitmap> bitmap;
  ComPtr<IWICBitmapSource> source;
  WICPixelFormatGUID format = GUID_WICPixelFormat32bppBGRA;
  // The worker is in an MTA. CopyPixels avoids apartment-bound bitmap locks.
  BYTE pixels[size * size * 4];
  UINT width = 0, height = 0;
  const bool valid =
      SUCCEEDED(factory->CreateBitmapFromHICON(icon, &bitmap)) &&
      SUCCEEDED(bitmap->GetSize(&width, &height)) && width > 0 && height > 0 &&
      width <= size && height <= size &&
      SUCCEEDED(WICConvertBitmapSource(format, bitmap.Get(), &source)) &&
      SUCCEEDED(source->CopyPixels(nullptr, width * 4, width * height * 4, pixels));
  if (valid) RestoreIconMask(icon, width, height, pixels);
  DestroyIcon(icon);
  if (!valid) return {};

  ComPtr<IStream> stream;
  ComPtr<IWICBitmapEncoder> encoder;
  ComPtr<IWICBitmapFrameEncode> frame;
  if (FAILED(CreateStreamOnHGlobal(nullptr, TRUE, &stream)) ||
      FAILED(factory->CreateEncoder(GUID_ContainerFormatPng, nullptr, &encoder)) ||
      FAILED(encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache)) ||
      FAILED(encoder->CreateNewFrame(&frame, nullptr)) ||
      FAILED(frame->Initialize(nullptr)) ||
      FAILED(frame->SetSize(width, height)) ||
      FAILED(frame->SetPixelFormat(&format)) ||
      format != GUID_WICPixelFormat32bppBGRA ||
      FAILED(frame->WritePixels(height, width * 4, width * height * 4, pixels)) ||
      FAILED(frame->Commit()) || FAILED(encoder->Commit())) {
    return {};
  }
  STATSTG stat{};
  if (FAILED(stream->Stat(&stat, STATFLAG_NONAME)) ||
      stat.cbSize.QuadPart > 65536 || !stat.cbSize.QuadPart ||
      FAILED(stream->Seek({}, STREAM_SEEK_SET, nullptr))) {
    return {};
  }
  std::vector<uint8_t> png(stat.cbSize.LowPart);
  if (stream->Read(png.data(), stat.cbSize.LowPart, nullptr) != S_OK) return {};
  return png;
}

#endif  // RUNNER_DESKTOP_ICON_H_
