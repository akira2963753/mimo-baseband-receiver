[目錄](SPEC.md) | 上一章: [Chapter 6. LDPC Decoder](06_ldpc.md) | 附錄: [A. Terms](A_terms.md)

# Chapter 7. System Integration

前面每章講一個模組。這章說明怎麼把它們接成 `MIMO_RX`: 一個 frame 的資料什麼時候在哪裡、三種 clock 之間怎麼傳資料、後面來不及時前面怎麼等, 以及怎麼測試。`MIMO_RX` 的 I/O 和規則寫在[第 1 章](01_input.md#13-io-specification), 系統的目標寫在 [6.4](06_ldpc.md#64-specifications)。

## 7.1 Preliminary

### Throughput and Latency

這兩個詞都和速度有關, 但是意思不同:

- **Throughput** (吞吐量): 每單位時間可以做完幾筆。
- **Latency** (延遲): 一筆資料從進去到出來要多久。

用洗衣服當例子, 洗 40 分鐘, 烘 40 分鐘。一批衣服要 80 分鐘才做完, 這是 latency。但是第一批在烘的時候, 第二批已經可以開始洗, 所以每 40 分鐘就完成一批, 這是 throughput。這種作法叫做 **pipeline**。

對我們的系統來說, throughput 是**一定要達到**的: 每 4 µs 進來一個 symbol, 每個模組都要在 4 µs 內做完自己的部分, 不然資料會越積越多, 最後遺失。Latency 只影響多久之後看到結果, 可以比 4 µs 長。

### Clock Domain

用同一個 clock 的電路合起來叫做一個 **clock domain**。Register 在 clock 的 rising edge 記下輸入, 而且輸入在那個時間點前後要保持穩定。資料從一個 domain 傳到另一個時, 兩邊的 rising edge 如果沒有關係, 就可能剛好在資料改變的時候去記, 得到不確定的值。這時需要 synchronizer 或雙時脈的 FIFO。

我們的三個 clock 由**同一個來源**產生, 而且 rising edge 對齊: 400 MHz 的每個 rising edge, 同時也是 800 MHz 和 1.6 GHz 的 rising edge。所以合成工具可以直接檢查兩邊之間的路徑來不來得及, 不需要 synchronizer。要解決的只剩下「快的一邊和慢的一邊, cycle 長度不同」的問題。

### Flow Control

前面做得比後面快的時候, 有兩種處理方式:

- **叫前面停**: 後面用 `ready` 告訴前面能不能送。兩邊的 `valid` 和 `ready` 都是 high 時, 才算傳了一筆。
- **先存起來**: 中間放一個 **FIFO** (First In First Out), 先進去的先出來。後面偶爾變慢時, 資料在 FIFO 裡排隊。

FIFO 只能處理**暫時**的快慢不同。如果後面平均就是比較慢, FIFO 再大也會滿。所以要先確認平均的速度夠, 再決定 FIFO 要多深。

## 7.2 Design Description

### One Frame

Fig. 7-1 是 RTL 模擬中一個 frame 的開頭, 只畫 lane 0。橘色是 pilot 的處理, 藍色和綠色是資料的處理, P0 到 P3 是 pilot symbol, D0 到 D2 是資料 symbol。這次模擬的 **y** 用最快的速度送, 每 5 cycles 一筆, 所以每個 symbol 在 3.2 µs 就送完, 剩下的 0.8 µs 是空的。

<div align="center">

![Fig. 7-1](fig/frame_time.svg)

**Fig. 7-1** 一個 frame 的開頭, 各模組在做什麼

</div>

1. **0 到 15.2 µs**: `CHE` 一邊收 pilot 一邊算, 每個 pilot symbol 得到 **H** 的一個 column, 存進 H memory。
2. **12.05 µs**: P3 的第一個 **H**(0) 存好之後, 4 個 column 都到齊, `QRD` 馬上開始算 k = 0, 不用等 P3 結束。到 17.24 µs 算完全部 255 個 k。
3. **15.98 µs**: 第一筆資料 **y**(0) 到達。這時 `QRD` 還沒有全部做完, 但是 k = 0 的 **Q** 和 **R** 在 12.17 µs 就好了。後面的每個 k 也都比 **y**(k) 早, 例如 k = 243 的在 17.02 µs 算好, 它的 **y** 在 19.01 µs 才到。
4. **15.98 到 19.13 µs**: `QHY`、`MIMO_DET` 和 `LLR` 一邊收一邊算, D0 最後一筆有用的 **y**(243) 到達之後 0.12 µs 就全部算完。
5. **19.13 µs 之後**: `DEINTER` 要等整個 symbol 到齊, 才能換順序讀出來。讀一個 codeword 要 243 cycles = 0.61 µs, 所以第一個 codeword 在 19.76 µs 交給 `LDPC_DEC`。
6. **19.99、20.84、21.65 µs**: 三個 codeword 依序解完輸出。

所以 D0 的 latency, 也就是從它的最後一個 **y** 到最後一筆 information bits, 大約是 2.5 µs, 大部分花在 `DEINTER` 和 `LDPC_DEC`。這段時間 D1 已經在前面的模組裡, 這就是 pipeline。

### Time Budget

每個模組都要在期限內做完。下表是各模組佔用的時間比例, 100% 代表剛好來得及, 沒有剩下的時間:

| 模組 | 期限 | 需要的 cycles | 可用的 cycles | 佔用 |
|---|---|---|---:|:---:|
| `CHE` | 每個 pilot symbol | 128 個 pilot x 8 = 1024 | 1600 | 64% |
| `QRD` | 每個 frame | 255 x 16 = 4080 | 64000 | 6% |
| `QHY` | 每個資料 symbol | 122 x 16 = 1952 | 6400 | 31% |
| `MIMO_DET` | 每個資料 symbol | 最慢的 frame 平均 35.6 x 122 = 4343 | 6400 | 68% |
| `LLR` | 每個資料 symbol | 122 | 6400 | 2% |
| `DEINTER` | 每個資料 symbol | 寫 243 + 讀 729 = 972 | 1600 | 61% |
| `LDPC_DEC` | 每個資料 symbol | 最久 3 x 1651 = 4953 | 6400 | 77% |

每列的 cycle 都是用那個模組自己的 clock 算的。4 µs 在 400 MHz 是 1600 cycles, 在 1.6 GHz 是 6400 cycles。

`QRD` 看起來很閒, 但是它不能慢很多。最後一個 pilot symbol 開始之後它才有事做, 而且每個 k 的 **Q** 和 **R**, 都要比第一個資料 symbol 的 **y**(k) 早算好 ([3.2](03_qrd.md#hardware-architecture))。

`CHE` 到 `LDPC_DEC` 之中, 只有 `MIMO_DET` 和 `LDPC_DEC` 的時間會隨資料改變, 其他都是固定的。所以這兩個前面需要能存資料的地方, 也就是 FIFO 和 `DEINTER` 的 SRAM。

### Clock Domains

各模組用的 clock 和它們之間的連接:

| Clock | Period | 使用的部分 |
|---|:---:|---|
| `clk`, 400 MHz | 2.5 ns | 輸入、`CHE`、所有 SRAM (`LDPC_DEC` 內部的除外)、`DEINTER` |
| `clk_2x`, 800 MHz | 1.25 ns | `QRD` |
| `clk_4x`, 1.6 GHz | 0.625 ns | `QHY`、FIFO、`MIMO_DET`、`LLR`、`LDPC_DEC` 和輸出 |

慢的 clock 比較容易合成, 也比較省電, 所以只有真的需要速度的部分才用快的。SRAM 大多用 400 MHz, 因為它的讀寫比一般的邏輯慢。

三個 clock 對齊之後, 還要解決三種情況:

**(1) 慢到快, 只能收一次**: H memory 用 400 MHz, 讀出來的一個 column 會維持 1 個 `clk` cycle, 也就是 `clk_2x` 的 2 個 cycle。`QRD` 如果在兩個 cycle 都看到 `in_valid` 是 high, 就會收到兩次。`QHY` 更多, 會收到 4 次。

作法是讓快的一邊知道現在是第幾個 cycle, 如 Fig. 7-2 所示:

<div align="center">

![Fig. 7-2](fig/clock_phase.svg)

**Fig. 7-2** 用 clk_toggle 找出 clk_4x 的第幾個 cycle

</div>

- `clk_toggle` 用 `clk`, 每個 cycle 反轉一次。
- `clk_toggle_4x` 用 `clk_4x`, 把 `clk_toggle` 晚一個 cycle 記下來。
- 兩者只有在 `clk` 的 cycle 剛開始時不同, 所以 XOR 之後就是 `first_quarter`, 每 4 個 `clk_4x` cycle 只有第一個是 high。

`QHY` 的 `in_valid` 只在 `first_quarter` 為 high, 就只會收到一次。`QRD` 用同樣的作法, 但是選第二個 cycle, 這樣從 SRAM 讀出來的資料有整個 2.5 ns 可以走到 `QRD`。

**(2) 快到慢, 不能漏掉資料**: `QRD` 的一個輸出 column 只維持 1.25 ns, 而 `clk` 每 2.5 ns 才看一次, 會漏掉一半。作法是用一組 **hold register** 把它多留一個 cycle。`QRD` 剛好每 2 個 cycle 輸出一個 column, 所以 `clk` 對每個 column 剛好看到一次。

**(3) 快到慢, 傳一個通知**: `MIMO_DET` 收下一筆時要通知 `clk` 那邊的控制電路。這個通知只有 0.625 ns, `clk` 很可能沒看到。作法是不送短的 pulse, 改成**每次通知就反轉一次** (`pop_toggle`)。反轉之後的值會一直維持, `clk` 只要和上次看到的值比較, 不同就代表有一次通知。前提是兩次通知之間要隔夠久, `MIMO_DET` 每筆至少隔 24 個 `clk_4x` cycle, 所以不會漏掉。

`LLR` 到 `DEINTER`、`DEINTER` 到 `LDPC_DEC` 之間則是用小的 FIFO, 因為一次可能連續來好幾筆。

### Flow Control Between y and MIMO_DET

輸入沒有辦法停, `MIMO_DET` 每筆需要的時間又不同, 所以中間有兩層空間:

```
y -> y memory (16) -> QHY -> FIFO (32) -> MIMO_DET -> LLR -> DEINTER -> LDPC_DEC
```

- **平常**: **y** 一到就讀出來給 `QHY`, 結果在 FIFO 排隊, y memory 幾乎是空的。
- **連續遇到很難解的資料**: `MIMO_DET` 變慢, FIFO 慢慢變滿。滿的時候 `QHY` 不再拿新的 **y**, 新來的 **y** 就留在 y memory。
- **之後**: `MIMO_DET` 變快, FIFO 有空位, `QHY` 再繼續。

**怎麼保證 FIFO 不會溢出**: `QHY` 是 pipeline, 開始算之後就停不下來。如果等 FIFO 滿了才停, 還在 `QHY` 裡面的資料就沒有地方放。所以控制電路數的不是 FIFO 裡有幾筆, 而是「已經從 y memory 讀出、`MIMO_DET` 還沒收下」的筆數, 叫做 `waiting`。每讀一筆就加 1, `MIMO_DET` 收下一筆就減 1, 到 32 就不再讀。這等於每一筆出發之前, 就先在 FIFO 訂好位置。

y memory 不用存很多, 因為平均的速度足夠。真的滿了就會遺失資料, 所以用模擬確認過: 時間模型中最多用到 6 筆, 故意讓 `MIMO_DET` 停下來把 FIFO 塞滿的測試中, 最多用到 10 筆, 都小於 16。

**DEINTER 和 LDPC_DEC** 之間用 `valid` 和 `ready`。`LDPC_DEC` 還在解的時候 `in_ready` 是 low, `DEINTER` 就保持輸出不變。`DEINTER` 自己沒有辦法叫 `LLR` 停, 它靠的是 SRAM 可以放兩個 symbol, 一邊寫新的, 一邊讀舊的。

### Pilot and Data

`MIMO_RX` 只靠 `in_start` 和 `in_k` 知道現在在哪裡。`in_start` 把 symbol counter 歸 0, 之後每次收到 `in_k` = 255 就加 1:

| Symbol counter | 這個 symbol 是 | **y** 送去哪裡 |
|:---:|---|---|
| 0 到 3 | Pilot | `CHE`, counter 的值就是 `in_tx` |
| 4 到 19 | 資料 | k 小於 244 的, 偶數送到 lane 0, 奇數送到 lane 1 |

y(255) 雖然不使用, 但是要靠它知道一個 symbol 結束了。

**R 和 y 怎麼配對**: 每筆 **y** 要用同一個 k 的 **Q** 和 **R**。兩邊都是照 k 的順序處理, 所以不用傳位址, 讀 memory 的 counter 從 0 數到 121 再回到 0 就好。同一組 **Q** 和 **R** 會被 16 個資料 symbol 重複讀 16 次, 直到下一個 frame 才會被新的蓋掉。

## 7.3 Verification

### Test Flow

每個模組先單獨測試, 最後再測整個 `MIMO_RX`。流程都一樣:

1. Python (`01_sw/gen`) 產生輸入, 存成 hex 檔。
2. Testbench 把輸入送進 RTL, 同時算出 golden。需要計算的模組用 SystemVerilog 的浮點數 `real` 算。
3. 比較 RTL 的輸出和 golden, 誤差要在各章規定的範圍內。
4. SVA (SystemVerilog Assertion) 同時檢查規則, 例如 `out_valid` 為 low 時輸出要是 0。

輸入刻意包含幾種容易出錯的情況: 用最快的速度連續送、隨機的空檔, 以及在 `in_valid` 為 low 時送 unknown。如果 RTL 用到不該用的值, unknown 會一路傳到輸出, 馬上就會被發現。

| Testbench | 和什麼比 | 測試的數量 |
|---|---|---|
| `CHE` | 浮點的 **H** | 40800 筆輸出 |
| `QRD` | 浮點的 **R**, 以及 **Q**<sup>H</sup> 乘回 **H** | 30600 個矩陣 |
| `QHY` | 浮點的 **Q**<sup>H</sup>**y** | 30500 筆 |
| `MIMO_DET` | 浮點 Best-First 的距離 | 30500 筆 |
| `LLR` | 浮點的 LLR | 30500 筆 |
| `DEINTER` | 每個 LLR 的位置 | 288 個 codeword |
| `LDPC_DEC` | 浮點解碼器解錯的數量 | 30000 個 codeword |
| `MIMO_RX` | TX 送出的 information bits | 10 個 frame, 960 個 codeword |

為什麼不要求每個 bit 都和 Python 相同? 因為內部可以有不同的作法, 例如 `QRD` 用 CORDIC, golden 用的是另一種算法。重點是誤差夠小, 不影響最後的錯誤率。`DEINTER` 只是搬資料, 所以它要完全相同。

`MIMO_RX` 比的是真正的答案, 也就是 TX 一開始送出的 bit。這樣就算每個模組單獨都對, 只要接線或順序有錯, 也會被抓到。

### What Is Not Covered

- **`LDPC_DEC` 的 30000 個 codeword 還沒跑完**: 目前只確認過較少的數量, 一次最多 900 個。[6.4](06_ldpc.md#64-specifications) 的 FER 規則要跑完全部才算確認。
- **還沒有合成**: 所有結果都是 RTL 模擬, 三個 clock 能不能達到還不知道, 也沒有 gate-level 模擬。
- **y memory 和 FIFO 滿的情況**: 用另外的壓力測試檢查過, 還沒有加進正式的 testbench。
- **真實的環境**: 通道在一個 frame 內不變, 同步和頻率誤差假設已經處理好, σ² 也假設已經知道。

## 7.4 Note

還沒決定的項目:

| 項目 | 目前的建議 | 說明 |
|---|---|---|
| 三個 clock 的來源 | 同一個 PLL 除頻 | 合成時要設成同一個來源, 工具才會檢查它們之間的路徑 |
| 資料 symbol 結束到輸出的時間 | 12 µs 以內 | RTL 模擬最多 2.90 µs, 合成後 pipeline 變長也還有很多空間 |
| 1.6 GHz 達不到時 | 先多切 pipeline | `MIMO_DET` 可以降到 1.2 GHz ([4.6](04_mimo_det.md#46-note)), 但是 `LDPC_DEC` 的時間會不夠 |

---

[目錄](SPEC.md) | 上一章: [Chapter 6. LDPC Decoder](06_ldpc.md) | 附錄: [A. Terms](A_terms.md)
