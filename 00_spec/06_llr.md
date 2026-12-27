[目錄](SPEC.md) | 上一章: [Chapter 5. MIMO Detector](05_mimo_det.md) | 下一章: [Chapter 7. LDPC Decoder](07_ldpc.md)

# Chapter 6. LLR and Deinterleaver

本章說明將 `MIMO_DET` 的結果轉換為 LDPC decoder 輸入的兩個步驟。

- **輸入**: [第 5 章](05_mimo_det.md)的最佳答案、其距離和 16 個對立距離。
- **輸出**: 每個 coded bit 的 LLR, 依照 codeword 的順序排列, 由[第 7 章](07_ldpc.md)的 `LDPC_DEC` 使用。
- **模組**: `LLR` 計算每個 bit 的可信程度, `DEINTER` 還原 bit 的順序。

## 6.1 Preliminary

`MIMO_DET` 的 4 個符號各帶 4 bits, 可以直接轉換為 16 個 0 或 1。但是各 bit 的可信程度不同, LDPC decoder 取得這項資訊時, 可以更正較多的錯誤。

### Definition of LLR

**LLR** (Log-Likelihood Ratio) 是表示可信程度的數值, 定義是該 bit 為 0 和為 1 的機率比取自然對數:

```math
LLR(b) = \ln \frac{P(b = 0)}{P(b = 1)}
```

正負號表示 bit 的判斷結果, LLR 大於等於 0 時判斷為 0。絕對值越大表示越可信:

| LLR 的絕對值 | 判斷正確的機率 |
|:---:|:---:|
| 0 | 50% |
| 1 | 73% |
| 2 | 88% |
| 4 | 98.2% |
| 7.5 (本設計的最大值) | 99.94% |

### LLR from Distances

LLR 可以由距離計算:

1. 雜訊越大, 出現的機率越低。距離為 d 的答案, 其機率與 exp(-d / σ²) 成正比。
2. b = 0 的機率是所有 b = 0 的答案的機率總和。exp 隨距離快速下降, 總和主要由距離最小的一項決定, 因此只保留該項。這個近似稱為 **max-log**。
3. 代入定義式, 對數和指數抵消, 得到:

```math
LLR(b) = \frac{d_1 - d_0}{\sigma^2}
```

d0 是該 bit 為 0 的所有答案中最小的距離, d1 是該 bit 為 1 的最小距離, σ² 是雜訊能量。

除以 σ² 表示相同的距離差在雜訊較小時較可信。例如距離差是 0.4 時, σ² = 0.1 的 LLR 是 4, σ² = 0.4 的 LLR 是 1。

以 [5.1 的例子](05_mimo_det.md#second-distance)計算, σ² = 1, 最佳答案的距離是 0.37。x1 的兩個 bits 是 0 和 1, 對立距離都是 1.97。因此第 0 個 bit 的 LLR 是 (1.97 - 0.37) / 1 = **+1.6**, 第 1 個 bit 是 **-1.6**。

## 6.2 Design of LLR

### Calculation

`MIMO_DET` 提供計算所需的兩個距離: 最佳答案的距離 `in_ped` 和每個 bit 的對立距離 `in_other`。最佳答案的 bit 是 0 時, d0 是 `in_ped`, d1 是 `in_other`; bit 是 1 時相反。因此:

```math
LLR(b) = \pm \frac{d_{other} - d_{best}}{\sigma^2}
```

最佳答案的 bit 是 0 時取正號, 是 1 時取負號。對立距離不小於最佳答案的距離, 因此相減的結果不是負值。

硬體對 16 個 bits 各進行三個步驟:

1. `in_other` 減去 `in_ped`。
2. 乘以 1/σ²。輸入的參數是倒數, 因此不需要除法器。
3. 捨入, 超過 **7.5** 時輸出 7.5, 再加上正負號。

沒有出現過相反答案的 bits, `in_other` 是最大值 127, 以相同的步驟計算。

例如 `in_ped` = 6、`in_other` = 32、`in_inv_n0` = 10, 最佳答案的 bit 是 1:

1. 32 - 6 = 26, 即距離差 26 / 64 = 0.41。
2. 26 x 10 = 260。
3. (260 + 16) >> 5 = 8, 即 8 x 0.5 = 4.0。浮點的結果是 0.41 x 10 = 4.06, 誤差是 0.1 LSB。Bit 是 1, 因此輸出 **-4.0**。

### Quality of LLR

比較不同的位寬時, 以 LLR 的**資訊量** I 作為品質的指標。LLR 都正確且可信程度很高時, I 接近 1; LLR 與傳送的 bits 無關時, I 是 0; 判斷錯誤且可信程度很高時, I 大幅減少:

```math
I = 1 - \mathrm{mean}\left( \log_2\left( 1 + e^{-a\,x\,LLR} \right) \right)
```

傳送的 bit 是 0 時 x 為 +1, 是 1 時 x 為 -1。a 是所有 LLR 共用的倍數, 取使 I 最大的值, 原因是所有 LLR 乘以相同的倍數時, [第 7 章](07_ldpc.md#min-sum-decoding)的 Min-Sum 解碼結果不變。

SNR = 16 dB 時, I 約是 0.73, SNR 每增加 1 dB, I 增加 0.0488。因此 I 的減少量除以 0.0488, 即是所需 SNR 增加的 dB 數。以同一批資料直接比較時, 這個方法所需的資料量遠少於 FER。計算的程式是 `02_fxp/information.py`。

### Word Length

`LLR` 需要決定輸入 1/σ² 和輸出 LLR 的格式。SNR = 16 dB 的結果如 Fig. 6-1 所示, 上限訂為 0.05 dB。

<div align="center">

![Fig. 6-1](fig/llr_width.svg)

**Fig. 6-1** LLR 的位寬

</div>

| 訊號 | 選定的格式 | Bits | 所需的 SNR 增加 |
|---|:---:|:---:|:---:|
| 輸入 1/σ² | U5.0 | 5 | +0.012 dB |
| 輸出 LLR | S3.1 | 5 | -0.002 dB |

- **1/σ²**: 圖中是捨入誤差最大的情況, 即相差半個 LSB。最大值 31 對應 SNR = 20.9 dB, SNR 更高時也使用 31。
- **LLR 的 LSB** (中圖): 採用 1/2, 更小的 LSB 沒有改善。採用 1 時, 加上 LDPC 之後, FER 所需的 SNR 增加約 0.05 dB。
- **LLR 的範圍** (右圖): 採用 ±8。範圍過小時, 無法區分不同的可信程度。範圍過大時結果也略差, 原因是部分 bits 沒有出現過相反的答案, 其可信程度被高估, 限制範圍可以降低這些 bits 的影響。

### Architecture of LLR

`LLR` 的硬體架構如 Fig. 6-2 所示。16 個 bits 各有一組相同的電路, 圖中灰底的虛線框是其中一組, 標示為 lane。此處的 lane 是 bit 的運算電路, 與 [2.3](02_architecture.md#23-two-lanes) 的兩條 lane 不同。16 組電路同時運算, 因此每個 cycle 可以接收一筆。

<div align="center">

![Fig. 6-2](fig/llr_block.svg)

**Fig. 6-2** LLR 的硬體架構

</div>

1. **Subtract**: `in_other` 減去 `in_ped`。同時將 `in_x` 的符號編號轉換為 [Gray code](01_system_model.md#11-symbol-and-16-psk), 取出對應的 bit。
2. **Multiply**: 乘以 1/σ²。
3. **Round, Limit and Sign**: 距離的 1 LSB 是 1/64, LLR 的 1 LSB 是 1/2, 相差 32 倍, 因此加 16 再右移 5 bits 完成捨入。結果超過 15 時設為 15, 即 7.5。最後由 mux 依照 bit 的值選擇: 0 時輸出正值, 1 時輸出負值。

Latency 是 **3 cycles**。

16 個乘法器的大小各是 7 x 5 bits, 面積小。改用 4 個乘法器輪流計算也符合時間限制, 但是 `MIMO_DET` 可能在連續 6 個 cycles 各輸出一筆, 因此需要增加一個 FIFO, 每筆 142 bits。估計減少的面積與 FIFO 的面積相近, 因此採用較簡單的 16 個乘法器。

## 6.3 Design of DEINTER

### Function

`DEINTER` 進行 [1.9](01_system_model.md#19-interleaving) 的 interleaving 的反向運算。TX 將一條 lane 的第 i 個 bit 配置到位置 p = (1201 x i) mod 1944。`LLR` 的輸出依照位置 p 的順序到達, `DEINTER` 將一個 symbol 的 1944 個 LLR 存入 memory, 再依照 i 的順序輸出。

`LDPC_DEC` 每次接收 27 個 LLR, 對應到 i 連續的 27 個 bits。這 27 個 LLR 分散在整個 symbol 中。若將所有 LLR 存入 register, 2 個 symbol 需要 19440 bits。因此本設計將 LLR 存入 SRAM, 只有正在整理的一個 codeword 存入 register。

### Architecture of DEINTER

`DEINTER` 的硬體架構如 Fig. 6-3 所示。

<div align="center">

![Fig. 6-3](fig/deinter_block.svg)

**Fig. 6-3** DEINTER 的硬體架構

</div>

1. **Change Clock**: `LLR` 使用 1.6 GHz, 其後的電路使用 400 MHz, 兩者之間以 FIFO 連接。`MIMO_DET` 最多連續輸出 6 筆, 而相鄰兩筆的輸入至少間隔 24 cycles, 因此 FIFO 最多使用 7 筆, 深度是 8。
2. **Store in Arrival Order**: 依照到達的順序寫入 512 x 45 bits 的 single-port SRAM, 一格儲存 8 個 LLR (40 bits)。一個 symbol 使用 243 格, SRAM 可以儲存兩個 symbol。讀寫同時發生時寫入優先, 因為輸入無法暫停。
3. **Pick One Codeword**: 讀出整個 symbol, 只將屬於目前 codeword 的 LLR 寫入 **Collector**。3 個 codeword 共讀取 3 次。
4. **Send 27 LLRs**: Collector 收齊一個 codeword 之後, 每個 cycle 輸出 27 個 LLR。

### Address Mapping

Collector 有 27 個 bank, 每個 bank 儲存 24 個 LLR。位置 p 的 LLR 存入 bank (p mod 27)。1944 是 27 的倍數, 因此每次輸出的 27 個 LLR 分別位於 27 個不同的 bank, 而且 bank 和輸出之間的接線固定。

Bank 內的位址由 p 反推 i 得到。因為 (1201 x 1753) mod 1944 = 1, 所以:

```math
i = (1753 \times p) \bmod 1944, \qquad column = \lfloor i / 27 \rfloor
```

column 的範圍是 0 到 71: 除以 24 的商是 codeword 編號, 餘數是 bank 內的位址。硬體不需要計算上式的乘法: p 增加 27 時, column 增加 25 (mod 72), 因此只需要加法。

例如 p = 28, 是 subcarrier 1 的 TX 天線 3 的第 0 個 bit:

1. 28 mod 27 = 1, 因此存入 **bank 1**。
2. i = (1753 x 28) mod 1944 = 484。
3. 484 / 27 = 17 餘 25, 因此 column 是 17。17 / 24 = 0 餘 17, 因此屬於 **codeword 0**, 存入 bank 1 的**位址 17**。
4. 輸出 column 17 時, bank 1 的值連接到 `out_llr[25]`, 25 是步驟 3 的餘數。

同一個 bank 的 p = 1 時, i = 1753, 1753 / 27 = 64 餘 25, 同樣連接到 `out_llr[25]`, 因此接線固定。其 column 64 除以 24 是 2 餘 16, 屬於 codeword 2。

### Timing

一個 symbol 寫入 243 次, 讀取 3 x 243 = 729 次, 共 972 cycles, 佔 4 µs (1600 cycles) 的 61%。以 200 個 frame 模擬, `LDPC_DEC` 的每個 codeword 都使用 525 cycles 時, 一個 symbol 讀取完畢之後, 至少經過 213 cycles 才被新的 symbol 覆寫。Frame 結束之後, 最長 5.1 µs 完成最後一個 codeword 的解碼。

## 6.4 I/O Specification

`LLR`:

| Signal name | Direction | Bit width | Definition |
|---|---|:---:|---|
| `clk` | input | 1 | 1.6 GHz clock. |
| `rst_n` | input | 1 | Asynchronous active-low reset. |
| `in_valid` | input | 1 | 其他 input 有效時為 high. |
| `in_k` | input | 7 | Lane 內的 subcarrier 編號, 範圍 [0, 121]. |
| `in_x [0:3]` | input | 4 x 4 | `MIMO_DET` 的最佳答案. |
| `in_ped` | input | 7 | 最佳答案的距離, U1.6. |
| `in_other [0:3][0:3]` | input | 7 x 16 | 16 個對立距離, U1.6. Index 與 `MIMO_DET` 相同. |
| `in_inv_n0` | input | 5 | 1/σ², U5.0. 同一個 frame 內不變. |
| `out_valid` | output | 1 | `out_k` 和 `out_llr` 有效時為 high. |
| `out_k` | output | 7 | Lane 內的 subcarrier 編號, 範圍 [0, 121]. |
| `out_llr [0:3][0:3]` | output | 5 x 16 | 16 個 LLR, S3.1. Index 與 `in_other` 相同. |

`DEINTER`:

| Signal name | Direction | Bit width | Definition |
|---|---|:---:|---|
| `clk_fast` | input | 1 | 1.6 GHz clock, `in_valid`、`in_k`、`in_llr` 使用. |
| `clk` | input | 1 | 400 MHz clock, 其他訊號使用. |
| `rst_n` | input | 1 | Asynchronous active-low reset. |
| `in_valid` | input | 1 | `in_k` 和 `in_llr` 有效時為 high. |
| `in_k` | input | 7 | Lane 內的 subcarrier 編號, 範圍 [0, 121]. |
| `in_llr [0:3][0:3]` | input | 5 x 16 | `LLR` 的輸出. |
| `out_valid` | output | 1 | 其他 output 有效時為 high. |
| `out_ready` | input | 1 | LDPC decoder 可以接收資料時為 high. |
| `out_cw` | output | 2 | Codeword 編號, 範圍 [0, 2]. |
| `out_llr [0:26]` | output | 5 x 27 | 27 個 LLR, S3.1, 依照 codeword 的順序. |

## 6.5 Specifications

1. Module name: `LLR` 和 `DEINTER`。
2. Reset 是 **asynchronous**、**active-low**。Reset 後所有輸出必須為 **0**。
3. `LLR` 每接收一筆輸入, 輸出相同 subcarrier 的 16 個 LLR, 順序與輸入相同, latency 最多 **8 cycles** **(待定)**。輸入可能在連續的 cycle 都有資料。
4. LLR 大於等於 0 代表 bit 0, 絕對值不超過 **7.5**。
5. `DEINTER` 的一個 codeword 分 **24 次**輸出, 每次 27 個 LLR, codeword 依序是 0、1、2。`out_valid` 和 `out_ready` 都是 high 時完成一次輸出。`out_valid` 為 high 而 `out_ready` 為 low 時, 所有輸出必須保持不變。
6. `DEINTER` 輸出前一個 symbol 時, 必須能同時寫入下一個 symbol。`LDPC_DEC` 的每個 codeword 不超過 **525 cycles** (包含接收的 24 cycles) 時, 不可遺失資料。
7. `LLR` 的誤差: 最大 **1 LSB**, 平均最多 **0.5 LSB** (1 LSB = 1/2)。全部達到上限時, 所需的 SNR 增加 0.04 dB。
8. `DEINTER` 只改變順序, 不可改變 LLR 的值。
9. 兩個模組的 `out_valid` 為 low 時, 其他 output 必須為 **0**。

## 6.6 Sample Waveform

`LLR` 的輸入和輸出如 Fig. 6-4 所示。v0 到 v2 是 3 筆輸入, a0 到 a2 是對應的結果。

<div align="center">

![Fig. 6-4](fig/llr_wave.svg)

**Fig. 6-4** LLR 的輸入和輸出

</div>

`DEINTER` 輸出一個 codeword 的波形如 Fig. 6-5 所示。c0 到 c23 是 24 次輸出, 每次 27 個 LLR。輸出 c2 時 `out_ready` 為 low, 因此 c2 多維持一個 cycle。

<div align="center">

![Fig. 6-5](fig/deinter_wave.svg)

**Fig. 6-5** DEINTER 的輸出

</div>

## 6.7 Note

待定的項目:

| 項目 | 目前的建議 | 說明 |
|---|---|---|
| `LLR` 的 latency 上限 | 8 cycles | 目前的設計是 3 cycles。合成後可能需要增加 pipeline 的級數 |
| σ² 的來源 | 由外部輸入 `in_margin` (2σ²) 和 `in_inv_n0` (1/σ²) | 模擬中假設已知, 實際的 RX 需要自行估計。1/σ² 減少 10% 時, 所需的 SNR 增加 0.014 dB, 減少 20% 時增加 0.04 dB |
| Clock | 1.6 GHz 和 400 MHz | 合成後符合, 尚未進行 layout。兩個 clock 由同一個來源產生, 但是 FIFO 不要求兩者對齊 |

---

[目錄](SPEC.md) | 上一章: [Chapter 5. MIMO Detector](05_mimo_det.md) | 下一章: [Chapter 7. LDPC Decoder](07_ldpc.md)
