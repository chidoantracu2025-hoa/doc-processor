# Đặc tả nâng cấp `ai-doc-processor-v1.2.0_2.html` → Phiên bản `V1.2.1`
*(Tốc độ kéo 4 góc • Brain bất biến góc nghiêng • Hough Lines • Suy luận chéo theo bộ hồ sơ • Tự học & Tự xoay đúng chiều)*

## Mục tiêu & Yêu cầu chung
- **Phiên bản đầu ra:** Cập nhật tiêu đề, badge giao diện và log trạng thái từ `V1.2.0` lên **`V1.2.1`**.
- **Tương thích ngược hoàn toàn:** **Không** yêu cầu xóa bộ nhớ `Brain` cũ (`localStorage` / Google Sheets). Nếu thiếu các field mới (`fails`, `layoutFp`, `orientationFp`, `learnedRotation`), tự động gán giá trị mặc định an toàn.
- **Offline 100%:** Chỉ dùng JavaScript thuần và OpenCV (`window.cv`) đã tích hợp sẵn, không thêm thư viện ngoài.
- **An toàn bộ nhớ WASM:** Mọi đối tượng OpenCV (`cv.Mat`, `cv.MatVector`, ...) tạo ra phải được `.delete()` trong khối `finally`.

---

## Giai đoạn 1: Tối ưu tốc độ Kéo 4 góc & `learned_mask` bất biến góc nghiêng

### 1.1. Cache `modalPreviewCanvas` và gom frame bằng `requestAnimationFrame`
- Khai báo biến module cạnh `rotatedSourceCanvas`:
  ```js
  let modalPreviewCanvas = null;
  let quadRafId = 0;
  ```
- Tạo helper `buildModalPreviewCanvas()`:
  - Tính `maxDispW = Math.min(window.innerWidth - 64, 780)` và `maxDispH = Math.round(window.innerHeight * 0.56)`.
  - Scale `rotatedSourceCanvas` đúng **1 lần duy nhất** về `(dw, dh)` và vẽ vào `modalPreviewCanvas`.
- Gọi `buildModalPreviewCanvas()` ở cuối `rebuildRotatedSourceCanvas()` và khi cửa sổ `resize` lúc modal đang mở.
- Trong `drawInteractiveQuadEditor()`: vẽ `interCtx.drawImage(modalPreviewCanvas, 0, 0, dw, dh)` thay vì scale lại ảnh gốc 12MP ở mỗi khung hình.
- Trong `onPointerMove(e)`: cập nhật tọa độ góc rồi gom lệnh vẽ bằng `requestAnimationFrame` qua `quadRafId`.

### 1.2. Bỏ dò AI thừa khi mở modal Kéo 4 góc
- Trong `openQuadCropModal(pageId)`:
  - Nếu `page.detectedQuad && page.detectedQuad.length === 4`: **không** gọi `extractVisualFingerprint()` hay `findBestVisualCase()`. Dùng trực tiếp `page.matchedVisualId` và `page.matchedVisualName` để hiển thị `cropMatchedBar`.
  - Chỉ chạy lại fingerprint / tìm mẫu khi chưa có `page.detectedQuad` hoặc khi người dùng bấm nút **🤖 AI tự bắt lại 4 góc** (`btnAutoDetectInModal`).

### 1.3. Brain bất biến góc nghiêng & `learned_mask` dùng `minAreaRect`
1. **So khớp màu bất biến góc xoay trong `findBestVisualCase()` / `computeVisualSimilarity()`:**
   - Thêm hàm `computeColorProfileSimilarity(fpA, item)` dựa trên `borderHsv`, `centerHsv`, `redRatio`, `blueRatio`, `whiteRatio`, `edgeDensity`, và khoảng cách với `item.colorProfile.docRgb` / `bgRgb` (nếu có).
   - Cho phép khớp `visualCase` khi **`rotationInvariantColorSim >= 0.80`** dù `lumaGrid 4×4` bị lệch do giấy nghiêng hoặc đặt lệch chỗ.
2. **Nâng cấp `detectDocumentQuadLearnedMask()`:**
   - **Ưu tiên OpenCV:** đưa `clean` mask (`Uint8Array` kích thước `w × h`) vào `cv.matFromArray(h, w, cv.CV_8UC1, clean)` → `cv.findContours(..., cv.RETR_EXTERNAL, cv.CHAIN_APPROX_SIMPLE)` → chọn contour lớn nhất.
     - Bước A: Thử `cv.approxPolyDP` với `epsilon` trong `[0.015, 0.02, 0.03, 0.045, 0.06] * perimeter`. Nếu ra đúng **4 đỉnh lồi** hợp lệ (`isPlausibleDocumentQuad`) thì dùng ngay.
     - Bước B (fallback khi góc bo tròn/bóng đổ): Dùng `cv.minAreaRect(largestContour)` → lấy 4 đỉnh bằng `cv.RotatedRect.points(rect)`.
   - **Fallback thuần JS (khi chưa load OpenCV):** giữ nguyên tìm `bestComp`, thay cực trị `(x+y)`, `(x-y)` bằng Convex Hull / bounding box xoay góc tối ưu.
3. **Giảm lệ thuộc tọa độ cứng `directQuad`:**
   - Trong `detectDocumentQuadV4()` và `scoreDocumentQuadV2()`: khi `learned_mask`, `opencv`, hoặc `paper` đã tìm ra khung hợp lệ có `quadAspect` gần `vc.quadAspect`, ưu tiên ứng viên hình học thực tế. Chỉ dùng `directQuad` làm fallback cuối cùng.

---

## Giai đoạn 2: Bổ sung Hough Lines (Tầng 1) & Suy luận chéo theo bộ hồ sơ (Tầng 3)

### 2.1. Bộ dò đường biên bằng Hough Lines (`detectDocumentQuadHough`)
- Thêm hàm `detectDocumentQuadHough(srcCanvas, options = {})` (chạy khi `appState.opencvReady` là `true`):
  1. Resize ảnh tạm về cạnh dài tối đa `640px`, chuyển grayscale → `GaussianBlur(5×5)` → `Canny(50, 150)`.
  2. Chạy `cv.HoughLinesP(edges, lines, 1, Math.PI / 180, 60, minLineLen, 20)` với `minLineLen = Math.round(Math.min(w, h) * 0.22)`.
  3. Phân loại các đoạn thẳng thành 2 nhóm theo góc nghiêng (modulo `180°`):
     - Nhóm gần ngang (lệch `< 35°` so với trục ngang chủ đạo của các đoạn dài nhất).
     - Nhóm gần dọc (gần vuông góc với nhóm ngang, lệch `55°–125°`).
  4. Trong mỗi nhóm, chọn **2 đường thẳng đại diện ở 2 phía đối diện** (xa nhau nhất nhưng không sát mép ảnh vô lý, ưu tiên đoạn dài và gần màu biên của `learnedVisualCase` nếu có).
  5. Tính 4 giao điểm của 2 đường ngang × 2 đường dọc bằng `intersectLines2D()`, quy đổi về tọa độ ảnh gốc.
  6. Kiểm tra bằng `isPlausibleDocumentQuad(quad, srcCanvas)`. Nếu hợp lệ, trả về `{ quad: orderQuadCorners(quad), method: 'hough' }`.
- Đưa ứng viên `hough` vào `detectDocumentQuadV4()` để tham gia chấm điểm và đồng thuận (`consensus`) trong `finalizeDocumentQuadCandidates()`.
- Trong `scoreDocumentQuadV2()`: cộng trọng số ưu tiên cho `candMethod === 'hough'` (ví dụ `+0.045`), đặc biệt hiệu quả khi contour thông thường bị đứt nét do bóng tay hoặc lóa sáng.

### 2.2. Suy luận chéo theo bộ hồ sơ (`Set-level Contextual Reasoning`)
- Trong vòng lặp xử lý hàng loạt (`btnRunAgent` click handler):
  1. Khởi tạo `const setContextMap = new Map();` theo `page.setKey`.
  2. Sau khi xử lý xong mỗi trang đạt độ tin cậy cao (`review.level === 'ok'` hoặc `confidence >= 0.70`), lưu/cập nhật ngữ cảnh cho bộ `page.setKey`:
     ```js
     setContextMap.set(page.setKey, {
       docType: finalDoc.docType,
       preferSpread: Boolean(aspect > 1.55 && finalDoc.docType === 'GCN'),
       expectedAspect: aspect,
       expectedArea: quadAreaRatio(detectRes.quad),
       dominantRotation: page.rotation || 0,
       matchedVisualCase: matchedVisual || prev?.matchedVisualCase || null
     });
     ```
  3. Khi xử lý các trang **tiếp theo trong cùng `setKey`**, truyền `setContext = setContextMap.get(page.setKey)` vào `detectDocumentQuadV4()` và `scoreDocumentQuadV2()`:
     - Nếu trang sau chưa khớp rõ `visualCase` (ví dụ trang trắng mặt trong GCN bị chói đèn), kế thừa nhẹ `expectedAspect`, `preferSpread` và `docType` từ `setContext`.
     - Cộng điểm nhỏ (`+0.05` đến `+0.08`) cho ứng viên có `quadAspect` gần với `setContext.expectedAspect`.

---

## Giai đoạn 3: Nâng cấp khả năng tự học & tự xoay ảnh đúng chiều

### 3.1. Học hướng xoay trong `visualCases` và `ocrZoneTemplates`
1. **Gỡ bỏ giới hạn "chỉ học khi `rotation === 0`":**
   - Ở `applyCurrentCrop()` và `approvePage()`, khi người dùng bấm **🔄 Xoay 90°** rồi áp dụng cắt, vẫn lưu mẫu `visualCase` và bổ sung trường `learnedRotation` (`0 | 90 | 180 | 270`).
2. **Trích xuất dấu vân tay hướng chữ / bố cục (`orientationFp`):**
   - Thực hiện trên ảnh **đã xoay đúng chiều (`finalCanvas`)**:
     - `horizontalEdgeRatio`: mật độ cạnh ngang (thường cao hơn cạnh dọc trên văn bản nằm ngang đúng chiều).
     - `topBottomLumaDiff`: chênh lệch độ sáng / mật độ chữ giữa nửa trên (tiêu đề, quốc huy) và nửa dưới.
     - `layoutFp`: tái sử dụng `extractOcrLayoutFingerprint(canvas)` (`lumaGrid8x8` + `edgeGrid4x4`).
3. Khi người dùng xoay thủ công rồi bấm Áp dụng:
   - Lưu `learnedRotation = (page.rotation || 0) % 360`.
   - Cập nhật `orientationFp` của `visualCase` tương ứng dựa trên ảnh **sau khi đã xoay đúng**.

### 3.2. Hàm tự dự đoán góc xoay `predictAutoRotation(srcCanvas, visualCase, setContext)`
Trả về `{ rotation: 0|90|180|270, confidence: number, reason: string }`:
1. **Ưu tiên 1 — So khớp `orientationFp` từ `visualCase` đã học (4 hướng `0°, 90°, 180°, 270°`):**
   - Nếu `visualCase` có `orientationFp.layoutFp.lumaGrid8x8`, xoay nhanh canvas tạm kích thước nhỏ (`64×64` hoặc `96×96`) ở cả 4 góc `0°, 90°, 180°, 270°`.
   - Tính `computeOcrLayoutSimilarity(rotFp, visualCase.orientationFp.layoutFp)`.
   - Nếu góc tốt nhất (`bestRot`) vượt rõ góc thứ hai (`bestSim >= 0.72` và `bestSim - secondSim >= 0.06`), trả về `bestRot` với `confidence` cao.
2. **Ưu tiên 2 — Kế thừa góc xoay từ `setContext` & `deviceCalibrations`:**
   - Nếu các trang trước trong cùng bộ `setKey` (hoặc thiết bị cùng mã `M1/M2/...` có `samples >= 3`) đều có cùng `rotation` và ảnh hiện tại có tỷ lệ ngang/dọc lệch tương ứng so với `expectedAspect`, đề xuất xoay `90°` hoặc `270°`.
3. **Ưu tiên 3 — Heuristic mật độ dòng chữ ngang (Projection Profile):**
   - Trên ảnh đã cắt phẳng sơ bộ thu nhỏ (~`240px`): so sánh biên độ tương phản theo trục ngang (Sobel X) và dọc (Sobel Y) để phát hiện ảnh bị nằm **ngang ↔ dọc** (sai `90°/270°`).
4. **Cơ chế an toàn (Confidence Gate):**
   - Chỉ **tự động xoay** trong `btnRunAgent` khi `confidence >= 0.72`.
   - Nếu `confidence` ở mức trung bình (`0.50–0.71`), **không** tự xoay cứng mà gắn cảnh báo vào `page.review.reasons` (ví dụ: `"Nghi ngờ ảnh ngược/nghiêng 90°, bấm Kéo 4 góc để kiểm tra"`).

### 3.3. Tích hợp vào luồng xử lý & cập nhật phiên bản `V1.2.1`
- Trong `btnRunAgent`: sau khi cắt ảnh (và nếu `!page.manual`), gọi `predictAutoRotation()`:
  - Nếu `rotation !== 0 && confidence >= 0.72`: xoay `resultCanvas` bằng `rotateSource(resultCanvas, rotation)`, cập nhật `page.rotation = rotation` và ghi chú vào `page.aiNote` (`• 🔄 Tự xoay ${rotation}° theo mẫu đã học`).
- Trong `openQuadCropModal`: đảm bảo nút **🔄 Xoay 90°** gọi `rebuildRotatedSourceCanvas()` (có cập nhật `modalPreviewCanvas`) mượt mà.
- Cập nhật toàn bộ chuỗi hiển thị `V1.2.0` → **`V1.2.1`** ở `<title>`, `.badge-ai`, và các thông báo trạng thái `AI Vision Agent V1.2.1 sẵn sàng`.

---

## Checklist kiểm thử sau khi nâng cấp lên `V1.2.1`
- [ ] Dữ liệu cũ trong `localStorage` không có `orientationFp` / `learnedRotation` / `fails` / `layoutFp` vẫn load và chạy bình thường.
- [ ] Mở **Kéo 4 góc** trên ảnh lớn đã chạy AI mở gần như tức thì, kéo 4 chấm góc mượt không khựng.
- [ ] Nạp ảnh **cùng loại/màu giấy nhưng xoay nghiêng 15°–40°** → `learned_mask` (OpenCV `minAreaRect`) bám đúng 4 góc nghiêng, không bị `directQuad` kéo lệch.
- [ ] Ảnh bị bóng tay che 1 góc hoặc nền trùng màu nhẹ → ứng viên `hough` tính được giao điểm 4 góc và đồng thuận đúng.
- [ ] Bộ hồ sơ có trang 1 rõ + trang 2 trắng chói → trang 2 được `setContext` hỗ trợ chọn đúng tỷ lệ khung.
- [ ] Cắt tay & xoay đúng 1 ảnh mẫu bị ngược/ngang → lần sau nạp ảnh cùng loại bị xoay sai chiều, AI tự xoay đúng lại (hoặc cảnh báo nếu `confidence` trung bình).
- [ ] Không phát sinh lỗi rò rỉ bộ nhớ OpenCV (mọi `Mat` / `MatVector` đều `.delete()` trong `finally`).