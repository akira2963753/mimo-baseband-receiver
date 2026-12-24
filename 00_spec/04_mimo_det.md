[目錄](SPEC.md) | 上一章: [Chapter 3. QR Decomposition](03_qrd.md) | 下一章: [Chapter 5. LLR and Deinterleaver](05_llr.md)

# Chapter 4. MIMO Detector

> 這章目前是雛形, 只定義模組做什麼、I/O 和主要規則, 細節之後再補。

這章說明怎麼從[第 3 章](03_qrd.md)的結果找出最可能的 **x**。負責的模組是 `MIMO_DET`, 使用的方法是 **Best-First** 搜尋。

## 4.1 Preliminary

### Distance

[第 3 章](03_qrd.md)把 **y** 乘上 **Q** 的共軛轉置之後, 結果等於 **Rx** 加上雜訊。因為有雜訊, 就算代入正確的 **x**, 兩邊也不會剛好相等。最可能的 **x**, 就是讓兩邊差距最小的那一組。這個差距叫做**距離**:

```math
d(\mathbf{x}) = \sum_{i=0}^{3} \left| \tilde{y}_i - \sum_{j=i}^{3} r_{ij}\,x_j \right|^2
```

式子裡每個 layer 有一項, 而且 layer i 的那一項只和 x(i) 到 x3 有關。所以可以從 layer 3 開始, 每決定一個符號就加上一項。還沒加完 4 項的距離叫做 **PED** (Partial Euclidean Distance)。每一項都不是負的, 所以 PED 往下走只會變大或不變。

### Best-First Search

每個 layer 有 16 種符號, 全部試完要 65536 次。Best-First 只試比較有希望的。第一次從 layer 3 往下走, 每個 layer 都選距離最近的符號, 走到 layer 0 就得到第一組完整的答案。

之後回到前面的 layer, 換一個還沒試過的符號, 再往下走一次。這樣走一次叫做一圈 (**lap**), 每一圈得到一組完整的答案, 距離比較小的就留下來當作最佳答案。如果一個符號的 PED 已經不小於最佳答案的距離, 往下走也不可能更好, 就直接跳過。等到所有剩下的符號都可以跳過, 搜尋就結束。

## 4.2 Design Description

### Algorithm

每一圈依照下面的順序, 決定從哪個 layer 開始換符號:

1. **Layer 1**: 換下一個近的符號, 最多試 2 個。
2. **Layer 2**: 換下一個近的符號, 最多試 8 個。
3. **Layer 3**: 一次拿接下來的 2 個符號, 各自接上最近的 layer 2 符號, PED 比較小的往下走, 另一個留到後面。最多試 16 個。

第一圈從第 3 項開始。之後每一圈, 前一項沒有值得試的符號, 才輪到下一項。Layer 0 永遠選最近的符號。

### Performance

試完所有組合、選出距離最小的答案, 叫做 **ML** (Maximum Likelihood), 是 detector 能做到的最好結果。我們用 **BER** (Bit Error Rate), 也就是錯誤的 bit 佔所有 bit 的比例, 來比較 Best-First 和 ML 差多少。比較時有兩個選擇:

- **距離的算法**: **L2** 是 4.1 的公式, 每個 layer 加上實部平方 + 虛部平方。**L1** 改成加上 |實部| + |虛部|, 不用算平方, 但是距離最小的答案不一定是 ML 的答案。
- **排序**: **Sorted QRD** 會先調整 **H** 的 column 順序再分解, 讓最先解的 layer 比較不容易錯, 但是要多一個排序的電路。

結果如 Fig. 4-1 所示, 右圖是左圖灰色框的放大。在 BER = 3 x 10<sup>-3</sup> 的虛線上, 每條線比 ML 往右多少, 就是多需要多少 SNR。

<div align="center">

![Fig. 4-1](fig/ber_detector.svg)

**Fig. 4-1** Best-First 和 ML 的 BER, 使用真正的 H, 還沒有經過 LDPC

</div>

我們採用 **QRD + Best-First (L2)**, 只比 ML 多需要 **0.04 dB**。L1 多需要約 0.4 dB, 搜尋的圈數也是 L2 的約 2 倍, 所以不採用。用 L2 時, 有沒有排序幾乎沒有差別, 所以省下排序的電路。

接上 LDPC 之後, 不排序的影響會比較明顯。這時看的是 **FER** (Frame Error Rate), 也就是解碼之後還有錯的 codeword 比例: FER = 1% 需要的 SNR 是 16.1 dB, 排序時是 15.8 dB。SNR = 16 dB 時, 平均要走 9 圈, 排序時是 6 圈。[6.4 的目標](06_ldpc.md#64-specifications)是 16.5 dB, 所以仍然達得到, 留給定點化的空間是 0.4 dB。

### Word Length

Detector 的位寬分成兩部分: 輸出的距離, 和內部計算用的位寬。SNR 都是 16 dB, 輸入用[第 3 章](03_qrd.md#word-length)選定的格式。結果如 Fig. 4-2 所示, 上排是輸出, 下排是內部。

<div align="center">

![Fig. 4-2](fig/detector_width.svg)

**Fig. 4-2** MIMO_DET 的位寬

</div>

**輸出的距離**: 搜尋時也用這個距離決定哪一組答案比較好, 所以位寬不夠會選錯答案。圖中看的是需要的 SNR 增加多少, 上限訂為 0.05 dB。左圖固定範圍, 改變最小間隔; 右圖固定最小間隔, 改變範圍。選 **U1.6**, 需要的 SNR 只增加 0.003 dB。

**內部的計算**: 每試一個符號, 要先扣掉前面 layer 已經決定的符號, 得到 z, 再扣掉這個 layer 正在試的符號, 得到 e, 最後把 e 的平方加進距離:

```math
z_i = \tilde{y}_i - \sum_{j=i+1}^{3} r_{ij}\,x_j, \qquad e_i = z_i - r_{ii}\,x_i, \qquad d = \sum_{i=0}^{3} |e_i|^2
```

符號 x 是圓上的 16 個點, 所以乘上 x 就是乘上固定的 cos 和 sin。要決定位寬的有三個:

| 訊號 | 選定的格式 | Bits | 說明 |
|---|:---:|:---:|---|
| z, 和計算 z 用到的 ỹ、r x | S3.8 | 12 | 只做加減法, 多 1 個 bit 的代價小 |
| e | S2.7 | 10 | 接著要平方。實部或虛部的絕對值到 1 以上時, 距離直接當成最大值, 所以平方電路的輸入只要 7 bits |
| cos, sin | U0.7 | 7 | 要和 **R** 相乘 |

這三個是**建議值**, 不是規則。RTL 可以用別的位寬, 只要符合 4.4 的規則 7 和 8。

內部位寬的影響很小, 用 SNR 比較需要非常多資料, 所以改用規則 7 的指標: 每一筆答案的距離比 golden 遠多少。圖中畫的是平均, 上限是 1/16 LSB, 掃其中一個時, 另外兩個用 12 個小數 bits。e 用 S2.6 或 cos 用 U0.6 時, 平均雖然在上限以內, 但是超過 2 LSB 的資料比 0.5% 多一點, 所以不選。

三個一起縮小時, 損失會累加, 所以還要一起測。24 種組合中有 14 種符合規則 7。總 bits 最少的組合裡, 三個都用 7 個小數 bits 的誤差最小, 但是仍然很接近上限, 所以讓 z 多 1 個 bit。用約 20 萬筆資料確認的結果是:

| 小數 bits (z, e, cos) | 平均比 golden 遠 | 超過 2 LSB 的資料 |
|:---:|:---:|:---:|
| 7, 7, 7 | 0.058 LSB | 0.48% |
| **8, 7, 7 (採用)** | **0.051 LSB** | **0.40%** |
| 規則 7 的上限 | 0.0625 LSB | 0.5% |

採用的組合和浮點的搜尋相比, 需要的 SNR 沒有可以量到的差別 (誤差範圍 ±0.004 dB), 平均走 7.8 圈。

RTL 還要注意兩點:

- **整數 bits**: z 要 3 個, e 要 2 個。兩個都少 1 個時, 需要的 SNR 會多約 0.02 dB。
- **切掉小數**: 內部減少小數 bits 時直接切掉, 不做捨入, 可以省下加法器。切掉之後的 z 和 e 要視為多半個 LSB, 才不會一直偏小。距離每加一個 layer 平均少 0.5 LSB, 4 個 layer 共少 2 LSB, 所以輸出 `out_ped` 時要加回 2 LSB。

照這個作法寫成的 bit-true 模型是 `02_fxp/detector_fxp.py`, 寫 RTL 時可以拿來逐步比對。

### Hardware Architecture

硬體是一條 4 級的 pipeline, 每個 layer 一級, 走完一次就是一圈。每一筆 **y** 要等這一圈算完, 才知道下一圈從哪裡開始, 所以 pipeline 裡同時放 4 筆不同 subcarrier 的資料輪流使用, 每一級才不會空著。

### Input

`in_valid` 和 `in_ready` 都是 high 時, 收進一筆 `QHY` 算好的結果和同一個 subcarrier 的 **R**。每一筆需要的圈數不同, 所以要用 `in_ready` 告訴前面能不能再送。

### Output

每一筆輸入對應一個輸出, 內容是最佳答案的 4 個符號和它的距離, 交給 `LLR`。

符號用編號 s = 0 到 15 表示, 代表角度是 22.5° x s、長度是 1 的複數:

```math
x = \cos(22.5^{\circ} \times s) + j\,\sin(22.5^{\circ} \times s)
```

它帶的 4 個 bit 是 `s ^ (s >> 1)`, 也就是 Gray code, 相鄰的符號只差一個 bit。

## 4.3 I/O Specification

| Signal name | Direction | Bit width | Definition |
|---|---|:---:|---|
| `clk` | input | 1 | Clock. |
| `rst_n` | input | 1 | Asynchronous active-low reset. |
| `in_valid` | input | 1 | `in_k`、`in_y`、`in_r` 有效時為 high. |
| `in_ready` | output | 1 | 可以收下一筆時為 high. |
| `in_k` | input | 7 | Subcarrier 編號, 範圍 [0, 121]. |
| `in_y_re [0:3]` | input | 10 x 4 | `QHY` 輸出的實部, index 是 layer, S3.6. |
| `in_y_im [0:3]` | input | 10 x 4 | 同上, 虛部. |
| `in_r_diag [0:3]` | input | 9 x 4 | **R**(k) 的對角線 r00, r11, r22, r33, 都是實數, S2.6. |
| `in_r_re [0:5]` | input | 9 x 6 | **R**(k) 的右上角, 依序是 r01, r02, r03, r12, r13, r23 的實部, S2.6. |
| `in_r_im [0:5]` | input | 9 x 6 | 同上, 虛部. |
| `out_valid` | output | 1 | 其他 output 有效時為 high. |
| `out_k` | output | 7 | Subcarrier 編號, 範圍 [0, 121]. |
| `out_x [0:3]` | output | 4 x 4 | 最佳答案的符號編號, index 是 layer, 也就是 TX 天線編號. |
| `out_ped` | output | 7 | 最佳答案的距離, U1.6. 超出範圍時輸出最大值 127. |

## 4.4 Specifications

1. Module name: `MIMO_DET`。
2. Reset 是 **asynchronous**、**active-low**。Reset 後 `out_valid` 要是 **0**。
3. 每個資料 symbol 處理 subcarrier 0 到 121, 共 **122 筆**。122 到 126 只放補 0 的 bit, 不用解 **(待定)**。
4. 平均每 **4 µs** 要處理完一個資料 symbol, 也就是 1.5 GHz 下平均每筆不超過 **49 cycles**。
5. 一筆資料最多走 **128 圈** **(待定)**, 到了就輸出目前的最佳答案。
6. 輸出的順序和輸入相同 **(待定)**。
7. `out_x` 的誤差: 用 4.1 的公式以浮點算出 `out_x` 的距離, 減掉 golden 答案的距離。平均最多 **1/16 LSB**, 超過 **2 LSB** 的資料最多 **0.5%** (1 LSB = 1/64)。
8. `out_ped` 的誤差: 和規則 7 算出的 `out_x` 距離比。平均最多 **1 LSB**, 超過 **4 LSB** 的資料最多 **0.5%** **(待定)**。

規則 7 不要求 `out_x` 和 golden 相同。兩組答案的距離幾乎一樣時, 選哪一組對錯誤率沒有差別, 所以比的是距離:

- 兩個距離都先限制在 2 以內再相減。
- `out_x` 的距離比 golden 小時, 算 0。
- 允許 0.5% 的資料超過, 是因為圈數和每個 layer 試的符號數都有上限, 捨入偶爾會讓搜尋走到不同的答案。

就算誤差全部用到上限, 需要的 SNR 也只增加 0.025 dB。

## 4.5 Note

還沒決定的項目:

| 項目 | 目前的建議 | 說明 |
|---|---|---|
| 圈數上限 | 128 | 設成 64 時 FER 會明顯變差。128 和沒有上限相比, SNR 約差 0.1 dB 以內 |
| 輸入的 FIFO | 需要 | 遇到比較難的資料時, 後面的要先排隊, 深度做時間預算時決定 |
| `out_ped` 的容許誤差 | 平均 1 LSB, 超過 4 LSB 的最多 0.5% | 做 `LLR` 的定點分析時確認 |
| 給 `LLR` 的輸出 | 只有最佳答案和它的距離 | 如果 `LLR` 也要用搜尋時走過的其他答案, 就要增加輸出 |

現有的 detector (MIMO-detector 專案的 v17n) 可以拿來改, 需要調整的地方:

| 項目 | 現有的 detector | 這個系統需要的 |
|---|---|---|
| **R** | 很多筆 **y** 共用一個 **R**, 換 **R** 要 reset | 每個 subcarrier 的 **R** 都不同, pipeline 裡的 4 筆要各自帶著自己的 **R** |
| PED 的範圍 | 4 bits, 最大 15/64 | 7 bits, 最大 127/64。SNR = 16 dB 時, 約 3/4 的資料連最佳答案的距離都超過 15/64 |
| 跳過符號的條件 | 查表, 比最佳答案的距離更嚴格 | 直接和最佳答案的距離比較, 因為時間足夠 |
| 圈數上限 | 沒有 | 要加上 |
| 輸出 | 符號的角度和 3-bit PED | 符號編號和完整的距離, 給 `LLR` 用 |

---

[目錄](SPEC.md) | 上一章: [Chapter 3. QR Decomposition](03_qrd.md) | 下一章: [Chapter 5. LLR and Deinterleaver](05_llr.md)
