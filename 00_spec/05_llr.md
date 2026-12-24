[目錄](SPEC.md) | 上一章: [Chapter 4. MIMO Detector](04_mimo_det.md) | 下一章: [Chapter 6. LDPC Decoder](06_ldpc.md)

# Chapter 5. LLR and Deinterleaver

> 這章目前是雛形, 只定義模組做什麼、I/O 和主要規則, 細節之後再補。

這章說明怎麼把 detector 的結果變成 LDPC decoder 需要的輸入。負責的模組有兩個: `LLR` 算出每個 bit 有多可信, `DEINTER` 把 bit 換回 codeword 原本的順序。

## 5.1 Preliminary

### LLR

Detector 找到的 4 個符號各帶 4 bits, 可以直接轉成 16 個 0 或 1。但是有些 bit 很確定, 有些只是勉強猜的, LDPC decoder 如果知道這個差別, 就能更正更多錯誤。

**LLR** (Log-Likelihood Ratio) 就是用來表示可信程度的數值。正負號代表這個 bit 是 0 或 1, 絕對值越大代表越確定。算法是比較兩個距離:

```math
LLR(b) = \frac{d_1 - d_0}{\sigma^2}
```

d0 是這個 bit 為 0 的所有答案中最小的距離, d1 是這個 bit 為 1 的最小距離, σ² 是雜訊的能量。LLR 大於等於 0 時, 這個 bit 判斷為 0。

### Interleaving

如果某個 subcarrier 的通道很差, 上面的 16 個 bit 會一起變得不可靠。LDPC 比較擅長更正分散的錯誤, 所以 TX 會先把 codeword 的 bit 順序打散再送出, 這個動作叫做 **interleaving**。RX 要把順序換回來, 叫做 **deinterleaving**。

## 5.2 Design Description

### LLR Calculation

`MIMO_DET` 已經給了需要的兩個距離: 最佳答案的距離 `in_ped`, 和每個 bit 對面的距離 `in_other` (見 [4.2 的 Second Distance](04_mimo_det.md#second-distance))。最佳答案的 bit 是 0 時, d0 是 `in_ped`, d1 是 `in_other`; bit 是 1 時相反。所以上面的公式可以寫成:

```math
LLR(b) = \pm \frac{d_{other} - d_{best}}{\sigma^2}
```

最佳答案的 bit 是 0 時取正號, 是 1 時取負號。對面的距離不會比最佳答案的小, 所以相減的結果不會是負的。

硬體對 16 個 bit 各做三步:

1. `in_other` 減掉 `in_ped`。
2. 乘上 1/σ²。除法不好做, 所以輸入的是倒數。
3. 捨入, 超過 **7.5** 時輸出 7.5, 再加上正負號。

沒有遇過相反答案的 bit, `in_other` 是最大值 127, 一樣照這三步算, 不用特別處理。

### Quality of LLR

改變位寬之後, 要知道 LLR 變差多少。這裡用的是 LLR 帶的**資訊量**: LLR 每次都說對而且很確定時是 1, 完全沒有幫助時是 0, 說錯而且很確定時會扣很多。

```math
I = 1 - \mathrm{mean}\left( \log_2\left( 1 + e^{-a\,x\,LLR} \right) \right)
```

x 在送出的 bit 是 0 時為 +1, 是 1 時為 -1。a 是所有 LLR 共用的倍數, 選讓 I 最大的那個, 因為全部的 LLR 一起放大或縮小, 不影響 Min-Sum 的解碼結果。

SNR = 16 dB 時, I 約為 0.73, SNR 每增加 1 dB, I 增加 0.0488。所以 I 減少多少, 除以 0.0488 就是需要的 SNR 增加多少 dB。同一批資料可以直接比較, 需要的資料比用 FER 少很多。計算的程式是 `02_fxp/information.py`。

### Word Length

`LLR` 要決定的是輸入 1/σ² 和輸出 LLR 的格式。SNR = 16 dB 的結果如 Fig. 5-1 所示, 上限訂為 0.05 dB。

<div align="center">

![Fig. 5-1](fig/llr_width.svg)

**Fig. 5-1** LLR 的位寬

</div>

| 訊號 | 選定的格式 | Bits | 需要的 SNR 增加 |
|---|:---:|:---:|:---:|
| 輸入 1/σ² | U5.0 | 5 | +0.012 dB |
| 輸出 LLR | S3.1 | 5 | -0.002 dB |

- **1/σ²**: 圖中是最差的捨入, 也就是剛好差半個間隔。範圍到 31, 對應 SNR = 20.9 dB, 更高的 SNR 也用 31。
- **LLR 的間隔** (中圖): 1/2 就夠了, 再細沒有好處。用 1 時, 接上 LDPC 的 FER 會多需要約 0.05 dB。
- **LLR 的範圍** (右圖): ±8 剛好。太小時分不出很確定和普通確定的 bit。太大時也會變差, 因為有些 bit 只是沒找到相反的答案, 其實沒那麼確定, 限制在 ±8 可以減少這些 bit 的影響。

### Deinterleaving

一個資料 symbol 有 3 個 codeword, 共 1944 bits。第 i 個 bit (i = 0 到 1943) 放在位置 p:

```math
p = (1201 \times i) \bmod 1944
```

位置 p 對應到 subcarrier p / 16 (取整數)、TX 天線 (p mod 16) / 4 (取整數)、該符號的第 (p mod 4) 個 bit, 第 0 個是 MSB。`DEINTER` 先把一個 symbol 的 LLR 存進 memory, 再照 i 的順序讀出來。

## 5.3 I/O Specification

`LLR`:

| Signal name | Direction | Bit width | Definition |
|---|---|:---:|---|
| `clk` | input | 1 | Clock. |
| `rst_n` | input | 1 | Asynchronous active-low reset. |
| `in_valid` | input | 1 | 其他 input 有效時為 high. |
| `in_k` | input | 7 | Subcarrier 編號. |
| `in_x [0:3]` | input | 4 x 4 | `MIMO_DET` 的最佳答案. |
| `in_ped` | input | 7 | 最佳答案的距離, U1.6. |
| `in_other [0:3][0:3]` | input | 7 x 16 | 16 個對面的距離, U1.6. Index 和 `MIMO_DET` 相同. |
| `in_inv_n0` | input | 5 | 1/σ², U5.0. 同一個 frame 內不變. |
| `out_valid` | output | 1 | `out_k` 和 `out_llr` 有效時為 high. |
| `out_k` | output | 7 | Subcarrier 編號. |
| `out_llr [0:3][0:3]` | output | 5 x 16 | 16 個 LLR, S3.1. Index 和 `in_other` 相同. |

`DEINTER`:

| Signal name | Direction | Bit width | Definition |
|---|---|:---:|---|
| `clk` | input | 1 | Clock. |
| `rst_n` | input | 1 | Asynchronous active-low reset. |
| `in_valid` | input | 1 | `in_k` 和 `in_llr` 有效時為 high. |
| `in_k` | input | 7 | Subcarrier 編號. |
| `in_llr [0:3][0:3]` | input | 5 x 16 | `LLR` 的輸出. |
| `out_valid` | output | 1 | 其他 output 有效時為 high. |
| `out_ready` | input | 1 | LDPC decoder 可以收資料時為 high. |
| `out_cw` | output | 2 | Codeword 編號, 範圍 [0, 2]. |
| `out_llr [0:26]` | output | 5 x 27 | 27 個 LLR, S3.1, 依照 codeword 的順序 **(待定)**. |

## 5.4 Specifications

1. Module name: `LLR` 和 `DEINTER`。
2. Reset 是 **asynchronous**、**active-low**。Reset 後 `out_valid` 要是 **0**。
3. `LLR` 每收到一筆輸入, 就輸出同一個 subcarrier 的 16 個 LLR。
4. LLR 大於等於 0 代表 bit 0, 絕對值不超過 **7.5**。
5. `DEINTER` 一個 codeword 分 **24 次**輸出, 每次 27 個 LLR, codeword 依序是 0、1、2 **(待定)**。
6. `DEINTER` 輸出前一個 symbol 的時候, 要能同時寫入下一個 symbol, 不能遺失資料。
7. `LLR` 的誤差: 最大 **1 LSB**, 平均最多 **0.5 LSB** (1 LSB = 1/2)。就算全部用到上限, 需要的 SNR 也只增加 0.04 dB。
8. `DEINTER` 只改變順序, LLR 的值不能改變。

## 5.5 Note

還沒決定的項目:

| 項目 | 目前的建議 | 說明 |
|---|---|---|
| `LLR` 的乘法器 | 4 個, 分 4 個 cycle 算完一筆 | `MIMO_DET` 平均 15 個 cycle 才輸出一筆, 不需要 16 個乘法器。前面可能要一個小的 FIFO |
| σ² 的來源 | 先由外部輸入 `in_margin` (2σ²) 和 `in_inv_n0` (1/σ²) | 模擬中假設已經知道, 實際的 RX 要自己估計。1/σ² 少 10% 時, 需要的 SNR 增加 0.014 dB, 少 20% 時增加 0.04 dB |
| Clock | `LLR` 用 1.5 GHz, `DEINTER` 讀出端用 375 MHz | 做時間預算時決定 |

---

[目錄](SPEC.md) | 上一章: [Chapter 4. MIMO Detector](04_mimo_det.md) | 下一章: [Chapter 6. LDPC Decoder](06_ldpc.md)
