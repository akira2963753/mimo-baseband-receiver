[目錄](SPEC.md) | 上一章: [Chapter 6. LLR and Deinterleaver](06_llr.md) | 下一章: [Chapter 8. System Integration](08_integration.md)

# Chapter 7. LDPC Decoder

本章說明以 LLR 更正錯誤並還原 information bits 的方法, 以及對應的硬體 `LDPC_DEC`。

- **輸入**: [第 6 章](06_llr.md)的 LLR, 依照 codeword 的順序。
- **輸出**: 324 個 information bits, 以及檢查式是否成立。這也是 `MIMO_RX` 的輸出。
- **所需的觀念**: [Error Correction Code](01_system_model.md#17-error-correction-code) 和 [LLR](06_llr.md#definition-of-llr)。

## 7.1 Preliminary

### LDPC Code

TX 由 324 個 information bits 計算 324 個檢查 bits, 組成 648 bits 的 codeword。合法的 codeword 必須同時滿足 324 條**檢查式** (parity check), 每條規定特定的數個 bits 中, 1 的個數是偶數。接收的 bits 有錯誤時, 部分檢查式不成立, 解碼器由此找出錯誤的位置。

例如一條檢查式包含 4 個 bits, TX 傳送 1、0、1、0, 1 的個數是 2, 因此成立。第二個 bit 誤判為 1 時, 1 的個數是 3, 檢查式不成立, 表示 4 個 bits 中有錯誤。只有一條檢查式時無法判斷錯誤的位置, 但是每個 bit 包含在多條檢查式中, 綜合各檢查式的結果即可判斷。

LDPC 是 Low-Density Parity-Check 的縮寫。Low density 表示每條檢查式只包含少數的 bits: 本系統是 648 個中的 7 或 8 個。包含的 bits 越少, 運算量越小。

本系統採用 IEEE 802.11n 的 LDPC code, 如 Fig. 7-1 所示。648 個 bits 分為 24 個 **column**, 每個 column 有 27 bits。324 條檢查式分為 **12 個 layer**, 每個 layer 有 27 條。此處的 layer 是檢查式的分組, 與[第 5 章](05_mimo_det.md)的 layer 無關。

<div align="center">

![Fig. 7-1](fig/ldpc_matrix.svg)

**Fig. 7-1** 檢查式和 bit 的關係, 一列是一個 layer

</div>

有顏色的格子表示該 layer 包含該 column, 數字是**轉動量**。轉動量是 s 時, 該 layer 的第 r 條檢查式包含該 column 的第 (r + s) mod 27 個 bit。

以 layer 1 為例, 它包含 column 0、1、4、6、7、8、13、14, 因此每條檢查式有 8 個 bits。第 0 條檢查式包含 column 0 的第 22 個 bit (轉動量 22) 和 column 4 的第 17 個 bit。第 5 條檢查式包含 column 0 的第 (5 + 22) mod 27 = 0 個 bit。

這種結構有利於硬體的實作:

- **平行運算**: 同一個 layer 的 27 條檢查式, 在每個 column 中使用的 bits 都不同, 因此可以同時計算。
- **接線簡單**: 27 條檢查式和 27 個 bits 的對應關係是一個轉動, 以一組 rotate 電路實現。
- **表格小**: 整個 code 只需要儲存 88 個格子的位置和轉動量。

### Min-Sum Decoding

解碼是重複的運算。每條檢查式由其他 bits 的 LLR 推測其中一個 bit 的值, 這個推測稱為**訊息** (message), 並加入該 bit 的 LLR。重複數次之後, 正確的 bits 的可信程度提高, 錯誤的 bits 被更正。

**Normalized Min-Sum** 是計算訊息的簡化方法: 絕對值是其他 bits 的 LLR 絕對值中最小的一個, 再乘以 0.875; 正負號是其他 bits 的正負號的乘積。這個方法只需要比較器和加法器, 依據如下:

- **正負號**: 檢查式規定 1 的個數是偶數。其他 bits 有奇數個 1 時, 該 bit 必須是 1; 有偶數個 1 時, 該 bit 必須是 0。負的 LLR 代表 1, 因此其他 bits 的正負號的乘積即是該 bit 應有的正負號。
- **絕對值取最小值**: 推測正確的條件是其他 bits 的判斷都正確, 因此可信程度由最不可信的 bit 決定。
- **乘以 0.875**: 只考慮最小值會高估可信程度, 因為其他 bits 也可能錯誤, 因此乘以小於 1 的係數補償。

以一條包含 4 個 bits 的檢查式為例。TX 傳送的都是 0, RX 的 LLR 是 4、-1、2.5、3。第二個 LLR 是負值, 判斷為 1, 因此是錯誤的 bit:

| Bit | LLR | 其他 bits 的最小絕對值 | 其他 bits 的正負號乘積 | 訊息 | 總和 |
|:---:|:---:|:---:|:---:|:---:|:---:|
| 0 | 4 | 1 | 負 | -0.875 | 3.125 |
| 1 | **-1** | 2.5 | 正 | +2.1875 | **1.1875** |
| 2 | 2.5 | 1 | 負 | -0.875 | 1.625 |
| 3 | 3 | 1 | 負 | -0.875 | 2.125 |

加入訊息之後 4 個值都是正值, 錯誤的 bit 被更正。其他 3 個 bits 的可信程度降低, 但是原本的 LLR 較大, 因此判斷結果不變。若只有 0 和 1 而沒有 LLR, 則無法判斷應更正哪一個 bit。

表中「其他 bits 的最小絕對值」只有兩種: 最小值所在的 bit 1 使用第二小的 2.5, 其他 bits 都使用最小的 1。因此硬體對每條檢查式只需要求出最小值和第二小的值。

## 7.2 Design Description

### Layered Decoding

解碼採用 **layered** 方式: 每次處理一個 layer, 完成後立即更新 LLR, 供下一個 layer 使用。12 個 layer 都處理完畢為一次 **iteration**。所有檢查式都成立時提早結束, 否則最多進行 **12 次** iteration。

另一種方式是 **flooding**: 所有檢查式使用相同的 LLR 計算, 完成後同時更新。Layered 的後續 layer 可以使用先前 layer 更新的結果, 因此達到相同的錯誤率所需的 iteration 數約是 flooding 的一半。

Iteration 的上限是錯誤率和運算時間之間的取捨。SNR = 15 dB 時, 上限為 8 次的 FER 是 1.14%, 12 次是 0.47%。增加為 14 次時是 0.38%, 仍在時間限制以內, 但是餘裕大幅減少。因此採用 12 次, 保留時間給合成後可能增加的 pipeline 級數。多數 codeword 提早結束, 16 dB 時平均只需要 3 次。

硬體儲存兩種值:

- **總和**: 每個 bit 目前的 LLR, 共 648 個, 初始值是輸入的 LLR。
- **訊息**: 每條檢查式上一次對每個 bit 的訊息, 共 2376 個, 初始值是 0。

同一條檢查式在每次 iteration 都重新計算, 而總和已包含其上一次的訊息。若不先扣除, 檢查式的輸入會包含自己先前的輸出, 使可信程度不正確地增加, 錯誤的判斷無法更正。因此需要儲存訊息。

處理一條檢查式時, 對其包含的 7 或 8 個 bits 進行三個步驟:

1. 總和減去該檢查式上一次的訊息, 得到其他來源的 LLR。
2. 求出絕對值的最小值和第二小的值, 乘以 0.875, 再加上正負號, 得到新的訊息。最小值所在的 bit 使用第二小的值, 其他 bits 使用最小值。
3. 新的訊息加上步驟 1 的結果, 得到新的總和。

解碼結束之後, 前 324 個總和的正負號即是 information bits, 大於等於 0 代表 bit 0。`out_ok` 表示檢查式是否全部成立。

`out_ok` 為 high 不保證結果正確。雜訊很大時, 解碼可能收斂到**另一個合法的 codeword**: 檢查式全部成立, 但不是 TX 傳送的 codeword。這種情況很少, SNR = 15 dB 時 30000 個 codeword 中有 1 個, 浮點的 decoder 也有相同的結果。實際的系統會在資料中加入 CRC (Cyclic Redundancy Check) 以檢查這種錯誤, 本設計不包含這個部分。

### Word Length

輸入的 LLR 在 [6.2](06_llr.md#word-length) 已選定 S3.1, 因此本節決定的是內部的位寬。指標是 FER, 與浮點的 decoder 使用相同的 LLR 比較, 再換算為所需 SNR 的增加量, 上限訂為 0.05 dB。SNR 採用 15.5 dB, 因為 16 dB 時錯誤太少, 需要大量的資料。兩者的 iteration 上限在這項分析中都是 8 次。結果如 Fig. 7-2 所示。

<div align="center">

![Fig. 7-2](fig/ldpc_width.svg)

**Fig. 7-2** LDPC_DEC 內部的位寬

</div>

| 訊號 | 選定的格式 | Bits | 說明 |
|---|:---:|:---:|---|
| 訊息 | S4.1 | 6 | 範圍是 ±15.5。減少 1 個 bit 時, 所需的 SNR 增加 0.5 dB |
| 總和 | S6.1 | 8 | 範圍是 ±63.5。減少 1 個 bit 時, 所需的 SNR 增加 0.09 dB |

- **LSB** (右圖): 訊息和總和都採用 1/2, 與輸入相同。採用 1 時增加 0.22 dB, 採用 1/4 沒有改善。
- **超出範圍**: 訊息和總和都必須飽和, 不可 overflow。總和減去上一次的訊息之後同樣限制在 8 bits, 對 FER 沒有影響。
- **乘以 0.875**: 不需要乘法器, 以 8 倍減去 1 倍, 再捨去最低的 3 個 bits。此處必須直接捨去, 不可四捨五入。採用四捨五入時, 2 以下的訊息乘以 0.875 之後不變, 所需的 SNR 增加約 0.15 dB。

採用上述格式時, 所需的 SNR 比浮點少 0.03 到 0.08 dB (依測試資料而定), 原因是捨去小數使較小的訊息更保守, 對這個 code 有利。

上述位寬是**建議值**, 不是規則。RTL 可以採用其他位寬, 但是必須符合 7.4 的規則 7。以此方法撰寫的整數模型是 `02_fxp/fxp_models/ldpc_fxp.py`, 可用於逐步比對 RTL。

### Memory

總和需要 648 x 8 = 5184 bits。儲存所有訊息需要 2376 x 6 = 14256 bits, 但是同一條檢查式的訊息只有兩種絕對值, 因此每條檢查式只需要儲存 21 bits: 最小值和第二小的值 (各 5 bits)、最小值的位置 (3 bits) 和 8 個正負號。324 條共 6804 bits, 少於原本的一半。

- **總和**存入 register: 每個 cycle 需要同時讀寫, 檢查時需要同時讀取 648 個正負號。
- **訊息**存入 register: 共 12 格, 一格儲存一個 layer, 27 x 21 = 567 bits。每個 layer 在一次 iteration 中讀寫各一次, 且不在同一個 cycle, 因此 single-port SRAM 也能提供足夠的存取次數。但是這個容量的 SRAM 無法在 1.6 GHz 下運作, 而且只有 12 格時, SRAM 的面積也大於 register, 因此採用 register。

訊息的讀取分為 2 cycles, 以縮短每個 cycle 的電路: 第一個 cycle 將 layer 編號轉換為 12 bits 的 one-hot (只有對應該 layer 的 bit 是 1), 第二個 cycle 以此從 12 格中選出一格。第一次 iteration 沒有上一次的訊息, 因此以 0 代替讀出的值。

### Hardware Architecture

一個 layer 的 27 條檢查式, 在每個使用的 column 中各使用一個 bit, 因此電路有 27 組相同的運算單元, 每個 cycle 處理一個 column。`LDPC_DEC` 的硬體架構如 Fig. 7-3 所示, 圖中標示 x 27 的方塊是每組運算單元各有一份的電路, 綠色圓圈是 pipeline 的級數。

<div align="center">

![Fig. 7-3](fig/ldpc_block.svg)

**Fig. 7-3** LDPC_DEC 的硬體架構

</div>

| Stage | 運算 | 說明 |
|:---:|---|---|
| 1 | 選擇 column | 從 24 個 column 選出 1 個, 即 27 個總和 |
| 2 | Rotate | 轉動 27 個總和的位置, 使每組運算單元取得對應的 bit。同時展開上一次的訊息 |
| 3 | Subtract | 減去上一次的訊息。結果存入 **Buffer**, 等待新的訊息 |
| 4 | Min Search | 每個 cycle 比較一個值, 記錄最小值和第二小的值, 7 或 8 個 cycles 後完成 |
| 5 | x 0.875 | 得到新的訊息, 存入 **Message Memory** |
| 6 | Add | 從 Buffer 讀出第 3 級的結果, 加上新的訊息 |
| 7 | Limit | 限制在 8 bits, 寫回總和 |

**Rotate**: 檢查式和 bit 的對應關係在每個 27 x 27 的區塊中是一個轉動量 (見 [7.1](#ldpc-code))。寫回總和時不轉回原本的位置, 下次使用時只轉動相差的量, 因此只需要一組 rotate 電路。例如 column 0 在 layer 1 的轉動量是 22, 在 layer 2 是 6。Layer 1 完成時該 column 的轉動量是 22, 因此 layer 2 只需要再轉動 (6 - 22) mod 27 = 11。

**Layer 的重疊**: 一個 layer 尚未全部寫回時, 下一個 layer 即可開始。相鄰的 layer 有 4 到 5 個共用的 column, 過早讀取會得到未更新的值。因此共用的 column 在前一個 layer 優先寫回, 在下一個 layer 最後讀取。每個 cycle 讀寫的 column 是固定的, 由 `01_sw/gen/ldpc_schedule.py` 計算, 在 RTL 中是三個表格。

**檢查**: 每次 iteration 結束時, 所有 column 的轉動量相同, 因此 324 條檢查式以固定的接線和 XOR 計算, 分為 3 cycles 完成。下一次 iteration 不等待檢查的結果即開始, 檢查式全部成立時停止。此時新的總和尚未寫回, 因此結果不受影響。

**運算時間**: 一次 iteration 是 **131 cycles**。24 個 column 由 400 MHz 的 `DEINTER` 經過 FIFO 輸入, 輸出 information bits 時即開始接收下一個 codeword。連續進行 12 次 iteration 時, 模擬中一個 codeword 最長是 1651 cycles, 低於上限 2100 cycles。

## 7.3 I/O Specification

| Signal name | Direction | Bit width | Definition |
|---|---|:---:|---|
| `clk` | input | 1 | 1.6 GHz clock. |
| `clk_slow` | input | 1 | 400 MHz clock, `in_valid`、`in_ready`、`in_cw`、`in_llr` 使用. |
| `rst_n` | input | 1 | Asynchronous active-low reset. |
| `in_valid` | input | 1 | `in_cw` 和 `in_llr` 有效時為 high. |
| `in_ready` | output | 1 | 可以接收資料時為 high。與 `in_valid` 都是 high 時完成一次接收. |
| `in_cw` | input | 2 | Codeword 編號, 範圍 [0, 2]. |
| `in_llr [0:26]` | input | 5 x 27 | 27 個 LLR, S3.1。一個 codeword 分 24 次輸入, 依照 bit 的順序. |
| `out_valid` | output | 1 | 其他 output 有效時為 high. |
| `out_cw` | output | 2 | Codeword 編號, 範圍 [0, 2]. |
| `out_bits` | output | 27 | Information bits, 一個 codeword 分 12 次輸出, 依照 bit 的順序. |
| `out_ok` | output | 1 | 該 codeword 的檢查式全部成立時為 high. |

每條 lane 有一個 `LDPC_DEC`, 兩者的輸出即是 `MIMO_RX` 的輸出。一個資料 symbol 的 codeword 0 到 2 由 lane 0 輸出, 3 到 5 由 lane 1 輸出, 兩條 lane 的輸出時間不一定相同。

## 7.4 Specifications

1. Module name: `LDPC_DEC`。
2. Reset 是 **asynchronous**、**active-low**。Reset 後所有的 `out_` 訊號必須為 **0**。`out_valid` 為 low 時, 其他 `out_` 訊號也必須為 **0**。
3. 每 **4 µs** 必須解完 3 個 codeword, 平均每個 2133 cycles。每個 codeword 最多 **2100 cycles**, 即 400 MHz 的 525 cycles。
4. 最多 **12 次** iteration, 檢查式全部成立時提早結束。
5. 輸出的 codeword 順序與輸入相同。一個 codeword 的 12 次輸出必須在**連續的 12 個 cycles**, 後續的電路無法要求暫停。
6. 檢查式沒有全部成立時, 仍然輸出 information bits, 但 `out_ok` 為 low。
7. 誤差以 FER 檢查: SNR = 15 dB, 至少 30000 個 codeword, RTL 解碼錯誤的數量最多是 golden 的 **1.14 倍**, 相當於所需的 SNR 增加 **0.05 dB**。Golden 是浮點的 decoder, 同樣最多 12 次 iteration, 兩者使用相同的 LLR。
8. `out_ok` 為 high 時, 輸出的 codeword 必須符合全部的檢查式。

## 7.5 Sample Waveform

輸入的波形與 [`DEINTER` 的輸出](06_llr.md#66-sample-waveform)相同, 因為兩個模組直接連接。

輸出一個 codeword 的波形如 Fig. 7-4 所示。b0 到 b11 是 12 次輸出, 每次 27 bits, b0 的最低位是第 0 個 information bit。12 次輸出連續, 中間沒有間隔。

<div align="center">

![Fig. 7-4](fig/ldpc_wave.svg)

**Fig. 7-4** LDPC_DEC 輸出一個 codeword, clk 是 1.6 GHz

</div>

`out_cw` 和 `out_ok` 在 12 次輸出中不變, 因此後續的電路在第一次輸出時即可得知檢查式是否全部成立。圖中是 codeword 0, 因此 `out_cw` 的值是 0。

## 7.6 Note

待定的項目:

| 項目 | 目前的建議 | 說明 |
|---|---|---|
| Code rate | 1/2 | 後續可能加入其他 code rate |
| Clock | 1.6 GHz | 合成後符合, 但是沒有餘裕。Layout 後可能限制頻率的是 Min Search, 其比較運算無法以 pipeline 分級, 但是取絕對值可以移到前一級 |

---

[目錄](SPEC.md) | 上一章: [Chapter 6. LLR and Deinterleaver](06_llr.md) | 下一章: [Chapter 8. System Integration](08_integration.md)
