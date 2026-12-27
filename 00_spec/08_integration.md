[目錄](SPEC.md) | 上一章: [Chapter 7. LDPC Decoder](07_ldpc.md)

# Chapter 8. System Integration

第 3 到 7 章分別說明各模組。本章說明模組之間的連接、整個 `MIMO_RX` 的時間安排、系統的目標和結果, 以及驗證的方法。`MIMO_RX` 的 I/O 和規則定義於[第 2 章](02_architecture.md#29-io-specification)。

## 8.1 Operation of One Frame

### Pilot and Data

`MIMO_RX` 以 `in_start` 和 `in_k` 判斷目前的位置。`in_start` 將 symbol counter 設為 0, 其後每次接收 `in_k` = 255 時加 1:

| Symbol counter | Symbol 的種類 | **y** 的目的地 |
|:---:|---|---|
| 0 到 3 | Pilot | `CHE`, counter 的值即是 `in_tx` |
| 4 到 19 | 資料 | k 小於 244 時, 偶數輸入 lane 0, 奇數輸入 lane 1 |

y(255) 的值不使用, 但是用於判斷一個 symbol 的結束。

每筆 **y** 必須使用相同 k 的 **Q** 和 **R**。兩者都依照 k 的順序處理, 因此不需要傳遞位址, memory 的讀取 counter 由 0 計數到 121 再回到 0。同一組 **Q** 和 **R** 由 16 個資料 symbol 重複讀取 16 次, 到下一個 frame 才被覆寫。

### Timeline

Fig. 8-1 是 RTL 模擬中一個 frame 的開頭, 只畫 lane 0。橘色是 pilot 的處理, 藍色和綠色是資料的處理, P0 到 P3 是 pilot symbol, D0 到 D2 是資料 symbol。模擬中的 **y** 以最小間隔輸入, 每 5 cycles 一筆, 因此每個 symbol 在 3.2 µs 內輸入完畢, 其餘的 0.8 µs 沒有資料。

<div align="center">

![Fig. 8-1](fig/frame_time.svg)

**Fig. 8-1** 一個 frame 的開頭, 各模組的運算時間

</div>

1. **0 到 15.2 µs**: `CHE` 接收 pilot 並同時運算, 每個 pilot symbol 產生 **H** 的一個 column, 存入 H memory。
2. **12.06 µs**: P3 的第一個 **H**(0) 存入之後, 4 個 column 齊全, `QRD` 開始計算 k = 0, 不等待 P3 結束。全部 255 個 k 在 17.27 µs 完成。
3. **16.00 µs**: 第一筆資料 **y**(0) 到達。此時 `QRD` 尚未全部完成, 但是 k = 0 的 **Q** 和 **R** 在 12.19 µs 已完成。其後每個 k 的 **Q** 和 **R** 都早於 **y**(k), 例如 k = 243 在 17.05 µs 完成, 其 **y** 在 19.04 µs 到達。
4. **16.00 到 19.07 µs**: `QHY`、`MIMO_DET` 和 `LLR` 接收資料並同時運算。此 frame 中, D0 在 lane 0 的最後一筆 **y**(242) 到達之後約 0.05 µs 完成。最後幾筆的圈數較多時, 完成的時間會延後。
5. **19.07 µs 之後**: `DEINTER` 在整個 symbol 到達之後, 才能依照 codeword 的順序讀出。讀取一個 codeword 需要 243 cycles = 0.61 µs, 因此第一個 codeword 在 19.69 µs 輸入 `LDPC_DEC`。
6. **20.01、20.75、21.43 µs**: 三個 codeword 依序解碼完成並輸出。

因此 D0 的 latency, 即從最後一筆 **y** 到最後一筆 information bits, 約是 2.2 µs, 主要是 `DEINTER` 和 `LDPC_DEC` 的時間。這段期間 D1 已在先前的模組中運算, 因此不影響 throughput。

### Time Budget

各模組佔用的時間比例如下表, 100% 表示所需的時間等於期限:

| 模組 | 期限 | 需要的 cycles | 可用的 cycles | 佔用 |
|---|---|---|---:|:---:|
| `CHE` | 每個 pilot symbol | 128 個 pilot x 8 = 1024 | 1600 | 64% |
| `QRD` | 每個 frame | 255 x 16 = 4080 | 64000 | 6% |
| `QHY` | 每個資料 symbol | 122 x 16 = 1952 | 6400 | 31% |
| `MIMO_DET` | 每個資料 symbol | 最慢的 frame 平均 39.9 x 122 = 4868 | 6400 | 76% |
| `LLR` | 每個資料 symbol | 122 | 6400 | 2% |
| `DEINTER` | 每個資料 symbol | 寫 243 + 讀 729 = 972 | 1600 | 61% |
| `LDPC_DEC` | 每個資料 symbol | 最久 3 x 1651 = 4953 | 6400 | 77% |

每列的 cycle 數以該模組的 clock 計算。

`QRD` 佔用的比例低, 但是不表示可以大幅降低速度。`QRD` 在最後一個 pilot symbol 開始之後才有輸入, 而每個 k 的 **Q** 和 **R** 必須早於第一個資料 symbol 的 **y**(k) 完成 (見 [4.2](04_qrd.md#timing-in-a-frame))。

`MIMO_DET` 和 `LDPC_DEC` 的運算時間隨資料改變, 其他模組的時間固定。因此這兩個模組的前方需要暫存資料, 分別是 FIFO 和 `DEINTER` 的 SRAM。

## 8.2 Connection of Modules

### Clock Domain

使用同一個 clock 的電路稱為一個 **clock domain**。Register 在 clock 的 rising edge 儲存輸入, 輸入在該時間點前後必須保持穩定。資料由一個 domain 傳遞到另一個 domain 時, 若兩個 clock 的 rising edge 沒有固定的關係, register 可能在資料改變時取樣, 得到不確定的值。此時需要 synchronizer 或雙時脈的 FIFO。

本設計的三個 clock 由**同一個來源**產生, 而且 rising edge 對齊: 400 MHz 的每個 rising edge 同時也是 800 MHz 和 1.6 GHz 的 rising edge。因此合成工具可以直接檢查不同 clock 之間的路徑, 不需要 synchronizer。需要處理的是兩側 cycle 長度不同的問題。

**Reset 的同步**: `rst_n` 由外部輸入, 與 clock 沒有固定的關係。`rst_n` 變為 low 時, 所有 register 立即清除, 不需要 clock。但是變為 high 的時間若接近 clock 的 rising edge, 部分 register 會進入不確定的值。`MIMO_DET` 的 slot 編號在 pipeline 中循環, 沒有新的資料會覆寫, 因此一旦錯誤就會一直保留。

因此 `MIMO_RX` 以兩個 `clk` 的 register 組成 **reset synchronizer**, 所有模組使用同步之後的 reset。此 reset 立即變為 low, 但是只在 `clk` 的 rising edge 之後才變為 high, 下一個 rising edge 之前所有 register 都已脫離 reset。`rst_n` 變為 high 之後, 至少 4 個 `clk` cycles 才能輸入第一筆資料。

### Clock Domain Crossing

不同 clock 之間的傳遞分為三種情況:

**(1) 由慢到快, 每筆資料只能接收一次**: H memory 使用 400 MHz, 讀出的一個 column 維持 1 個 `clk` cycle, 即 2 個 `clk_2x` cycles。若 `QRD` 在兩個 cycles 都接收到 `in_valid` 為 high, 同一筆資料會接收兩次。`QHY` 使用 1.6 GHz, 會接收 4 次。因此快的一側需要判斷目前是 `clk` cycle 中的第幾個 cycle, 如 Fig. 8-2 所示:

<div align="center">

![Fig. 8-2](fig/clock_phase.svg)

**Fig. 8-2** 以 clk_toggle 判斷 clk_4x 的第幾個 cycle

</div>

- `clk_toggle` 使用 `clk`, 每個 cycle 反轉一次。
- `clk_toggle_4x` 使用 `clk_4x`, 儲存延遲一個 cycle 的 `clk_toggle`。
- 兩者只在每個 `clk` cycle 的開頭不同, 因此 XOR 的結果 `first_quarter` 在每 4 個 `clk_4x` cycles 中只有第一個為 high。

`QHY` 的 `in_valid` 只在 `first_quarter` 為 high, 因此每筆資料只接收一次。`QRD` 採用相同的方法, 但是選擇第二個 cycle, 使 SRAM 讀出的資料有完整的 2.5 ns 傳遞到 `QRD`。

**(2) 由快到慢, 不可遺漏資料**: `QRD` 的一個輸出 column 只維持 1.25 ns, 而 `clk` 每 2.5 ns 取樣一次, 會遺漏一半的資料。因此以一組 **hold register** 將每個 column 多維持一個 cycle。`QRD` 每 2 cycles 輸出一個 column, 因此 `clk` 對每個 column 取樣一次。

**(3) 由快到慢, 傳遞一個通知**: `MIMO_DET` 接收一筆資料時, 需要通知 `clk` 的控制電路。這個通知只維持 0.625 ns, `clk` 可能無法取樣。因此不使用 pulse, 改為**每次通知時反轉一個訊號** (`pop_toggle`)。反轉之後的值保持不變, `clk` 與上一次取樣的值比較, 不同時即表示有一次通知。這個方法的前提是兩次通知之間有足夠的間隔。`MIMO_DET` 相鄰兩筆至少間隔 24 個 `clk_4x` cycles, 因此不會遺漏。

`LLR` 到 `DEINTER`、`DEINTER` 到 `LDPC_DEC` 之間可能在連續的 cycles 傳遞多筆資料, 因此使用小容量的 FIFO。

### Flow Control

前方模組的輸出速度暫時大於後方模組的處理速度時, 處理方式有兩種: 後方以 `ready` 要求前方暫停, 或以 FIFO 暫存資料。FIFO 只能處理**暫時**的速度差異。後方的平均速度較低時, 任何深度的 FIFO 都會滿。因此設計時先確認平均速度符合要求, 再決定 FIFO 的深度。

`MIMO_RX` 的輸入無法暫停, 而 `MIMO_DET` 每筆所需的時間不固定, 因此兩者之間有兩層暫存空間:

```
y -> y memory (16) -> QHY -> FIFO (32) -> MIMO_DET -> LLR -> DEINTER -> LDPC_DEC
```

- **一般情況**: **y** 到達後立即讀出並輸入 `QHY`, 結果在 FIFO 等待, y memory 幾乎沒有資料。
- **連續多筆資料的圈數較多時**: FIFO 的資料增加。FIFO 已滿時, `QHY` 停止讀取新的 **y**, 新的 **y** 保留在 y memory。
- **恢復**: `MIMO_DET` 處理完畢, FIFO 有空位之後, `QHY` 繼續運算。

**避免 FIFO overflow**: `QHY` 是 pipeline, 開始運算之後無法暫停。若在 FIFO 已滿時才停止, `QHY` 內部的資料沒有儲存的位置。因此控制電路計算的不是 FIFO 內的筆數, 而是已從 y memory 讀出、`MIMO_DET` 尚未接收的筆數, 稱為 `waiting`。每讀出一筆加 1, `MIMO_DET` 每接收一筆減 1, 達到 32 時停止讀取。因此每筆資料讀出之前, 已確保 FIFO 有對應的位置。

**y memory 的容量**: y memory 已滿時會遺失資料, 因此以模擬確認其容量。以 200 個 frame 的時間模型, **y** 持續以最小間隔輸入時, SNR = 16 dB 最多使用 8 筆, 15 dB 最多使用 15 筆, 都小於 16。SNR 更低而且持續以最小間隔輸入時可能不足。**y** 平均輸入時, 兩種 SNR 都只使用 1 筆。

**DEINTER 和 LDPC_DEC** 之間使用 `valid` 和 `ready`。`LDPC_DEC` 解碼期間 `in_ready` 為 low, `DEINTER` 的輸出保持不變。`DEINTER` 無法要求 `LLR` 暫停, 因此其 SRAM 可以儲存兩個 symbol, 寫入新的 symbol 時同時讀取前一個 symbol。

## 8.3 System Targets and Results

整個 `MIMO_RX` 的目標如下, 數值都是 **(待定)**:

| 項目 | 目標 |
|---|---|
| 資料速率 | 388.8 Mbps |
| FER | SNR = 16.5 dB 時不超過 1% |
| Clock | 1.6 GHz (`QHY`、`MIMO_DET`、`LLR`、`LDPC_DEC`), 800 MHz (`QRD`), 400 MHz (輸入、`CHE`、`DEINTER`) |
| Latency | 一個資料 symbol 輸入完畢之後, 12 µs 內輸出其 information bits |
| 定點化的損失 | 合計 0.3 dB: `CHE` 0.05, `QRD` 0.05, `MIMO_DET` 和 `LLR` 0.15, `LDPC_DEC` 0.05 |

**浮點模擬**: 整個系統達到 FER = 1% 所需的 SNR 是 **15.1 dB**, 其中通道估計的誤差約佔 1 dB。

**定點模擬**: 將 `CHE` 到 `LLR` 的輸入和輸出捨入為選定的格式, `LDPC_DEC` 採用整數模型, 結果是 **15.0 dB**。因此定點化的損失預算尚未使用, 保留給 RTL 的誤差。上述模擬的 iteration 上限是 8 次, 採用 12 次時所需的 SNR 不會增加。

**RTL 模擬**: SNR = 16.5 dB 時, 22 個 frame 共 2112 個 codeword 全部解碼正確。從一個資料 symbol 的最後一筆 **y** 到最後一筆 information bits, 最長是 **3.06 µs**。**y** 持續以最小間隔輸入 (每 5 cycles 一筆) 時, 最長是 **3.14 µs**。

**合成和 gate-level 模擬**: 整個 `MIMO_RX` 合成後, 三個 clock 的 setup 都沒有違反, 但是 800 MHz 和 1.6 GHz 沒有餘裕。以合成的 netlist 模擬 1 個 frame, 96 個 codeword 全部解碼正確。

## 8.4 Verification

### Test Flow

各模組先單獨測試, 再測試整個 `MIMO_RX`, 流程相同:

1. Python (`01_sw/gen`) 產生輸入, 儲存為 hex 檔。
2. Testbench 將輸入傳送到 RTL, 並同時計算 golden。需要計算的模組使用 SystemVerilog 的浮點數 `real`。
3. 比較 RTL 的輸出和 golden, 誤差必須在各章規定的範圍內。
4. SVA (SystemVerilog Assertion) 同時檢查介面的規則, 例如 `out_valid` 為 low 時輸出必須為 0。

輸入包含容易發生錯誤的情況: 以最小間隔連續輸入、隨機的間隔, 以及在 `in_valid` 為 low 時輸入 unknown。RTL 使用無效的輸入時, unknown 會傳遞到輸出, 因此可以檢查出來。

| Testbench | 比較的對象 | 測試的數量 |
|---|---|---|
| `CHE` | 浮點的 **H** | 40800 筆輸出 |
| `QRD` | 浮點的 **R**, 以及 **Q**<sup>H</sup> 乘回 **H** | 30600 個矩陣 |
| `QHY` | 浮點的 **Q**<sup>H</sup>**y** | 30500 筆 |
| `MIMO_DET` | 浮點 Best-First 的距離 | 30500 筆 |
| `LLR` | 浮點的 LLR | 30500 筆 |
| `DEINTER` | 每個 LLR 的位置 | 288 個 codeword |
| `LDPC_DEC` | 浮點解碼器解錯的數量 | 30000 個 codeword |
| `MIMO_RX` | TX 送出的 information bits | 10 個 frame, 960 個 codeword |

模組內部可以採用與 Python 不同的算法, 例如 `QRD` 使用 CORDIC, golden 使用另一種算法, 因此不要求每個 bit 相同, 只要求誤差不影響錯誤率。`DEINTER` 只改變資料的順序, 因此輸出必須完全相同。

`MIMO_RX` 的輸出與 TX 傳送的 information bits 比較, 因此可以檢查出模組之間的接線和順序錯誤。

### Limitations

- **Layout**: 尚未進行。合成沒有計入繞線的 delay, 因此 800 MHz 和 1.6 GHz 的電路在 layout 後可能需要再增加 pipeline 的級數。
- **Hold**: 合成後仍有 2 條路徑有很小的 hold 違反, 將於後續重新合成時修正。
- **Gate-level 模擬**: 只測試 1 個 frame。
- **y memory 和 FIFO 已滿的情況**: 已用另外的壓力測試檢查, 尚未加入正式的 testbench。
- **實際的環境**: 通道在一個 frame 內不變, 同步和頻率誤差假設已由前端處理, σ² 假設已知。

## 8.5 Note

待定的項目:

| 項目 | 目前的建議 | 說明 |
|---|---|---|
| 三個 clock 的來源 | 由同一個 PLL 除頻 | 合成時必須設定為同一個來源, 工具才會檢查其間的路徑 |
| 資料 symbol 結束到輸出的時間 | 12 µs 以內 | RTL 模擬最長是 3.14 µs, 增加 pipeline 級數仍有充分的餘裕 |
| 1.6 GHz 達不到時 | 優先增加 pipeline 的級數 | 1.2 GHz 時, `MIMO_DET` ([5.2](05_mimo_det.md#processing-time)) 和 `LDPC_DEC` 的時間都不足 |

---

[目錄](SPEC.md) | 上一章: [Chapter 7. LDPC Decoder](07_ldpc.md)
