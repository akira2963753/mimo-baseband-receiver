[目錄](SPEC.md) | 下一章: [Chapter 2. Channel Estimation](02_che.md)

# Chapter 1. Input Interface

這章先講整個系統需要的通訊觀念, 再說明資料怎麼進到我們的硬體: 每個 cycle 收到什麼、照什麼順序、多久收一次。

不熟的名詞可以查[附錄 A](A_terms.md)。

## 1.1 Preliminary

### Symbol and 16-PSK

無線電送出去的是一個弦波。傳送端可以改變它的兩個性質: **振幅** (多大) 和**相位** (從哪個角度開始)。這兩個數字剛好可以用一個**複數**表示: 複數的長度是振幅, 角度是相位。所以整份文件的訊號都是複數, 硬體裡每個訊號也都有實部和虛部兩個值。

要傳送 bit, 就先約定幾個固定的複數, 每個代表一種 bit 的組合。送出的那一個複數叫做**符號** (symbol)。我們用的是 **16-PSK** (Phase Shift Keying), 有 16 個符號, 如 Fig. 1-1 所示。它們的長度都是 1, 只有角度不同, 每個相差 360 / 16 = 22.5 度:

```math
x = \cos(22.5^{\circ} \times s) + j\,\sin(22.5^{\circ} \times s), \qquad s = 0, 1, \dots, 15
```

16 種選擇可以分辨 4 個 bit (2 的 4 次方 = 16), 所以一個符號帶 **4 bits**。例如要送 0010, 就送出角度 67.5 度的符號 (s = 3)。

<div align="center">

![Fig. 1-1](fig/psk16.svg)

**Fig. 1-1** 16-PSK 的 16 個符號, 橘色是 s = 3, 帶的 bit 是 0010

</div>

圖中的 4 個 bit 不是照 0、1、2、3 的順序排, 而是用 **Gray code**: 相鄰的兩個符號只差 1 個 bit。這樣做是因為雜訊最常讓接收端誤認成**隔壁**的符號, 用 Gray code 時只會錯 1 個 bit。如果照順序排, s = 7 (0111) 誤認成 s = 8 (1000), 4 個 bit 就全錯了。由編號 s 換算成 Gray code 只要一個 XOR: `s ^ (s >> 1)`。例如 s = 3 (0011), 右移一位是 0001, XOR 之後是 0010。

符號長度都是 1 對硬體也有好處: 乘上一個符號就是旋轉, 角度又只有 16 種, 所以不需要一般的乘法器, [第 4 章](04_mimo_det.md#hardware-architecture)會用到。

### MIMO

MIMO (Multiple-Input Multiple-Output) 用多根天線同時送出不同的資料, 讓同樣的頻寬傳更多 bit。我們的系統是 4x4, 也就是 4 根 TX 天線和 4 根 RX 天線。

4 根 TX 天線同時送出 x0 到 x3, 每個是一個 16-PSK 符號, 所以一次送出 4 x 4 = **16 bits**。這 4 個訊號在空中會混在一起。如 Fig. 1-2 所示, 每根 RX 天線收到的都是 4 個符號的混合。圖中用 y0 當例子, 4 種顏色各代表一根 TX 天線送到 RX 天線 0 的訊號。

<div align="center">

![Fig. 1-2](fig/mimo.svg)

**Fig. 1-2** 4x4 MIMO 通道

</div>

以 y0 為例, h 是每條路徑的增益 (複數), n 是雜訊:

```math
y_0 = h_{00}x_0 + h_{01}x_1 + h_{02}x_2 + h_{03}x_3 + n_0
```

4 根 RX 天線各有一條這樣的式子, 合起來寫成矩陣:

```math
\mathbf{y} = \mathbf{H}\mathbf{x} + \mathbf{n}
```

接收機的工作就是從 **y** 反推出 **x**。未知數有 4 個, 所以一定要湊齊 4 根天線的值才能解。

用小一點的例子看。假設只有 2 根 TX 天線和 2 根 RX 天線, 沒有雜訊, 通道用實數:

```math
\mathbf{H} = \begin{bmatrix} 3 & 1 \\ 4 & 2 \end{bmatrix}, \qquad \mathbf{x} = \begin{bmatrix} 1 \\ -1 \end{bmatrix}, \qquad \mathbf{y} = \mathbf{H}\mathbf{x} = \begin{bmatrix} 3 \times 1 + 1 \times (-1) \\ 4 \times 1 + 2 \times (-1) \end{bmatrix} = \begin{bmatrix} 2 \\ 2 \end{bmatrix}
```

只看第一根 RX 天線, 收到的是 2, 沒辦法知道 x0 和 x1 各是多少, 例如 (1, -1) 和 (0, 2) 都會得到 2。加上第二根天線的式子, 才能確定答案是 (1, -1)。[第 3 章](03_qrd.md)會用同一個例子說明怎麼有系統地解出來。

為什麼不同的 RX 天線會得到不同的式子? 因為天線的位置不同, 每條路徑的長度和反射都不一樣, 所以 16 個 h 都不同。如果兩根 RX 天線收到的混合方式幾乎一樣, 兩條式子就等於只有一條, 會很難解, 這時我們說通道的條件很差。

### Bandwidth

無線訊號會佔用一段頻率範圍, 這段範圍的寬度叫做**頻寬** (bandwidth)。例如 Wi-Fi 的一個 80 MHz 頻道, 佔用的是 5170 MHz 到 5250 MHz。頻寬越大, 每秒能傳的資料越多。

我們的頻寬是 **80 MHz**, 參考 IEEE 802.11ac (Wi-Fi 5)。802.11ac 有 20、40、80 和 160 MHz 四種模式, 其中 80 MHz 模式用 256 點的 FFT, 和我們的設計相同。我們只參考它的頻寬和時間參數, 並不相容, 例如我們用的是 16-PSK。

頻寬也決定了取樣的速度。要完整記錄 80 MHz 的 baseband 訊號, 每秒要取 80M 個複數 sample, 也就是每 **12.5 ns** 一個。

> **Note**: 80 MHz 是訊號的取樣速度, 不是硬體的 clock。硬體的 clock 是另外決定的, 可以快很多。我們最慢的 clock 是 400 MHz, 剛好是取樣速度的 5 倍。

### OFDM

無線訊號會經過不同長度的路徑, 先後到達接收端, 造成回音。80 MHz 的一個 sample 只有 12.5 ns, 而回音可以晚到 188 ns, 也就是 15 個 sample。如果直接一個接一個送出符號, 每個符號都會和前面 15 個符號的回音疊在一起, 很難分開。

OFDM (Orthogonal Frequency-Division Multiplexing) 的作法是**放慢速度, 但是同時送很多個**。它把 80 MHz 的頻寬切成 256 個很窄的小頻道, 每個小頻道叫做一個 **subcarrier**, 寬度是 80 MHz / 256 = 312.5 kHz。每根 TX 天線在每個 subcarrier 各送一個符號, 而且這個符號維持 3.2 µs, 比回音長很多。

拉長之後, RX 收到一個符號時, 會碰到兩種回音:

- **前一個符號的回音**: 它帶的是別的資料, 蓋到這個符號的開頭就是干擾, 必須擋掉。作法是在每個符號前面多送一段 **CP** (Cyclic Prefix), 讓這種回音落在 CP 裡, RX 再把 CP 丟掉。
- **這個符號自己的回音**: 它帶的是同一個資料, CP 不會擋掉它, 也不需要擋掉。它會留在收到的訊號裡, 變成通道 h 的一部分。

CP 的作法在下面的 [Cyclic Prefix](#cyclic-prefix) 說明, 這裡先看第二種回音為什麼沒有關係。一個 subcarrier 就是一個固定頻率的弦波。弦波加上它自己的回音 (晚一點到、弱一點的同一個弦波), 結果**還是同樣頻率的弦波**, 只有振幅和相位改變。振幅和相位的改變, 就是乘上一個複數 h。所以不管有幾條回音, 在一個 subcarrier 裡, 每一對天線之間的通道都只是一個複數, 4 x 4 對天線合起來就是一個 4x4 矩陣。上面的式子對每個 subcarrier k 都成立:

```math
\mathbf{y}(k) = \mathbf{H}(k)\,\mathbf{x}(k) + \mathbf{n}(k), \qquad k = 0, 1, \dots, 254
```

**每個 subcarrier 在一個資料 symbol 裡帶 16 bits**: **x**(k) 是 4 根 TX 天線的 4 個符號, 每個符號 4 bits。後面算資料量的時候都會用到這個數字。它包含更正錯誤用的檢查 bits, 真正的資料只有一半 (見 [Frame Format](#frame-format))。

不要和 **y**(k) 的 72 bits 弄混。72 bits 是硬體記錄收到的波形用的: 4 根天線, 每根有實部和虛部, 各 9 bits。接收機的工作, 就是從這 72 bits 找出 TX 送的是哪 16 bits。

式子也表示 256 個 subcarrier 互不影響, 可以**一個一個分開解**。除了 `CHE` 會參考左右的鄰居, 第 3、4 章的模組都是一次只處理一個 k。

k 只到 254, 因為最後的 subcarrier 255 不使用, 下面的 Pilot 會說明。

#### Cyclic Prefix

TX 一次送出 256 個 sample。如果一組接一組直接送, 中間沒有 CP, 回音會造成兩種干擾:

- **ISI** (Inter-Symbol Interference): 前一組的回音晚到, 蓋在這一組的開頭上。
- **ICI** (Inter-Carrier Interference): 這一組自己的回音也晚到, 所以在 256 個 sample 的範圍裡, 回音的弦波開頭缺了一段, 不是完整的弦波。FFT 分不開不完整的弦波, 它的能量會漏到別的 subcarrier。

所以 TX 在每一組前面再加 64 個 sample 的 CP。CP 是把這 256 個 sample 的最後 64 個複製一份放在最前面, 剛好解決這兩個問題:

- **擋掉前一組的回音**: 前一組的回音只會落在 CP 裡, 而 RX 會把 CP 丟掉, 所以沒有 ISI。
- **讓這一組自己的回音保持完整**: 這種回音還在, 但因為 CP 和結尾相同, 晚到的回音在 256 個 sample 裡看起來還是完整的弦波, 上面「弦波加回音還是弦波」才會成立, 所以沒有 ICI。

用數學來說, 通道對訊號做的是 linear convolution。CP 夠長的時候, 在留下來的 256 個 sample 裡, 它的結果和 **circular convolution** 相同。Circular convolution 經過 FFT 會變成每個 subcarrier 各自相乘, 就是上面的 **y**(k) = **H**(k) **x**(k) + **n**(k)。

代價是 CP 不帶新的資料, 佔了 64 / 320 = 20% 的時間。CP 的長度是 0.8 µs, 比最長的回音 188 ns 長, 所以夠用。這 320 個 sample 合起來是一個 **OFDM symbol**, 長度是:

```math
T_{sym} = \frac{256 + 64}{80\ \text{MHz}} = 4\ \mu s
```

這也是符號要拉長的原因。真正處理回音的是 CP, 而 CP 要多長由回音決定, 所以符號越長, CP 佔的時間比例就越小。

#### Conditions for One-Tap Equalization

只有一根天線時, y(k) = h(k) x(k) + n(k), 所以除以一個複數 h(k) 就能解出 x(k)。每個 subcarrier 只需要一個係數, 這種作法叫做 **one-tap equalizer**。它要成立, 必須符合下面的條件:

| 條件 | 不成立時 | 我們的系統 |
|---|---|---|
| CP 不短於最長的回音 | ISI 和 ICI | CP 是 800 ns, 最長的回音是 188 ns, 成立 |
| 通道在一個 OFDM symbol 內不變 | ICI | 通道模型在整個 frame 內不變, 成立 |
| TX 和 RX 的載波頻率相同 | ICI | 假設前面的同步電路已經處理好 |
| FFT 從正確的位置開始取 | 開始得太晚會取到下一組, 造成 ISI 和 ICI | 假設前面的同步電路已經處理好 |

我們有 4 根天線, 條件完全相同, 但是 h(k) 變成 4x4 的矩陣 **H**(k)。這些條件只保證 **subcarrier 之間**互不干擾, 同一個 subcarrier 裡 4 根 TX 天線的資料還是混在一起, 不能只除以一個數。把它們分開就是 `QRD`、`QHY` 和 `MIMO_DET` 的工作。

這些參數整理如下:

| 參數 | 數值 | 來源 |
|---|---|---|
| Bandwidth | 80 MHz | 參考 802.11ac 的 80 MHz 模式 |
| Sample 間隔 | 12.5 ns | 1 / 80 MHz |
| FFT 點數 | 256 | 參考 802.11ac 的 80 MHz 模式 |
| Subcarrier 寬度 | 312.5 kHz | 80 MHz / 256 |
| 資料部分的長度 | 3.2 µs | 256 x 12.5 ns |
| CP 長度 | 0.8 µs | 64 x 12.5 ns |
| OFDM symbol 長度 | 4 µs | 3.2 µs + 0.8 µs |

RX 的每根天線各自去掉 CP, 再做 256 點的 FFT。FFT 的作用是把混在一起的 256 個弦波分開, 算出每個頻率的振幅和相位, 所以會得到 256 個 subcarrier 的值。4 根天線排在一起是一張 4 x 256 的表, 如 Fig. 1-3 所示。表中的一個 column 就是一個 y(k), 也就是我們的硬體在**一個 cycle** 收到的資料。

<div align="center">

![Fig. 1-3](fig/ofdm.svg)

**Fig. 1-3** 4 根天線的 FFT 輸出

</div>

### Pilot

要從 **y** 解出 **x**, 必須先知道 **H**。但是 **H** 由環境決定, 例如天線的位置和牆壁的反射, RX 事先不會知道, 只能自己量。

量的方法是, TX 在傳資料之前, 先送一些**內容事先約定好的符號**, 叫做 **pilot**。Pilot 的值寫在規格裡, TX 和 RX 都知道, 所以它不帶任何資料, 唯一的用途是讓 RX 算出 **H**。

舉一個簡單的例子, 只有 1 根天線, 而且沒有雜訊:

1. 約定 pilot 的值是 2。TX 送出 2, RX 收到 1。
2. RX 知道原本是 2, 所以通道把訊號變成 1 / 2 = **0.5 倍**, 也就是 h = 0.5。
3. 接著 TX 送出資料, RX 收到 -0.5。
4. RX 用剛才算出的 h 還原: x = -0.5 / 0.5 = **-1**。

Pilot 和資料的差別:

| | Pilot | 資料 |
|---|---|---|
| 內容 | 事先約定, RX 知道 | RX 不知道 |
| Information bits | 沒有 | 有 |
| 用途 | 算出 **H** | 傳送 bit |

用來送 pilot 的 OFDM symbol 叫做 **pilot symbol**, 用來送資料的叫做**資料 symbol**。實際的系統有 4 根天線和雜訊, 完整的做法在[第 2 章](02_che.md)說明。

Pilot symbol 裡只有**偶數**的 subcarrier 放 pilot。相鄰 subcarrier 的通道很接近, 所以奇數 subcarrier 的通道可以用左右兩邊的平均得到, 例如 253 的通道是 252 和 254 的平均。最後的 255 左邊有 254, 右邊卻沒有 pilot, 沒辦法平均, 也就得不到通道。沒有通道就解不出資料, 所以 **subcarrier 255 不使用**, 可以用的是 0 到 254, 共 255 個 subcarrier。

### Noise and SNR

接收電路一定會有雜訊, 所以式子裡有 **n**。雜訊每次都不同, 沒辦法事先知道, 只能知道它平均有多大。**σ²** 是一根 RX 天線的雜訊的平均能量 (複數長度的平方的平均)。

**SNR** (Signal-to-Noise Ratio) 是訊號和雜訊的能量比。這份文件的定義是, 4 根 TX 天線的能量總和除以一根 RX 天線的 σ²。每根天線送出的符號長度是 1, 能量也是 1, 所以總和是 4:

```math
\text{SNR} = \frac{4}{\sigma^2}, \qquad \text{SNR (dB)} = 10 \log_{10} \frac{4}{\sigma^2}
```

能量比的範圍很大, 所以習慣用 **dB** 表示。每增加 10 dB 是 10 倍, 每增加 3 dB 約是 2 倍。我們的系統在 16 dB 附近工作, 雜訊的能量約是訊號的 1/40:

| SNR | 4 / σ² | σ² |
|:---:|:---:|:---:|
| 15 dB | 31.6 | 0.1265 |
| **16 dB** | **39.8** | **0.1005** |
| 16.5 dB | 44.7 | 0.0895 |
| 20 dB | 100 | 0.0400 |

後面常看到「需要的 SNR 增加 0.1 dB」這種說法。它的意思是, 要達到一樣的錯誤率, 訊號必須再強 0.1 dB。所以這個數字越小, 接收機越好。

硬體也需要知道雜訊有多大: `MIMO_DET` 要用 2σ² 決定搜尋多久, `LLR` 要用 1/σ² 計算可信程度。這兩個值由外部從 `in_margin` 和 `in_inv_n0` 輸入。以 16 dB 為例:

- `in_margin` = 2σ² = 0.201, 格式 U1.6 (見 [Number Format](#number-format)) 的間隔是 1/64, 0.201 x 64 = 12.9, 所以輸入 **13**。
- `in_inv_n0` = 1/σ² = 9.95, 格式 U5.0 只有整數, 所以輸入 **10**。

## 1.2 Design Description

### System Flow

Fig. 1-4 是整個系統。虛線框內的 `MIMO_RX` 是我們要做的硬體, 從 FFT 的輸出開始。虛線框外不用做成硬體: TX 和通道由 Python 產生, 同步、去 CP、FFT 假設前面已經完成。線上的數字 4 代表 4 根天線, 72 是一個 y(k) 的 bit 數。

`MIMO_RX` 裡的顏色代表功能: 橘色處理 pilot, 每個 frame 算一次; 藍色從資料中解出 **x** 和 LLR; 綠色把 LLR 還原成 information bits; **紫色**是 memory。

<div align="center">

![Fig. 1-4](fig/system.svg)

**Fig. 1-4** 系統架構

</div>

收到 pilot 時:

1. `CHE` (Channel Estimation) 用 pilot 算出每個 subcarrier 的 **H**, 存進 **H memory**。
2. `QRD` 把 **H** 分解成 **Q** 和 **R**, 存進 **QR memory**, 給後面的資料用。

收到資料時:

1. `QHY` 把 **y** 乘上 **Q** 的共軛轉置 (**Q**<sup>H</sup>**y**), 讓後面的搜尋變簡單。
2. `MIMO_DET` 用 Best-First 找出最可能的 **x**, `LLR` 算出每個 bit 有多可信。
3. `DEINTER` 還原 bit 的順序, `LDPC_DEC` 更正錯誤, 輸出 information bits。

每個模組的細節在後面的章節說明。

### Two Lanes

資料一直進來, 所以每個模組都必須在 4 µs 內做完一個 symbol 的工作, 不然會越積越多。`MIMO_DET` 和 `LDPC_DEC` 用 1.6 GHz 的 clock, 4 µs 是 6400 cycles。一個 symbol 有 244 筆 **y** 和 6 個 codeword (算法見 [Frame Format](#frame-format)), 所以一筆 **y** 只能用 6400 / 244 = 26.2 cycles, 一個 codeword 只能用 6400 / 6 = 1066 cycles。只有一份電路時都來不及:

| 模組 | 只有一份時, 每筆可用的 cycles | 需要的 cycles |
|---|:---:|:---:|
| `MIMO_DET` | 26.2 | 最慢的 frame 平均 35.6 |
| `LDPC_DEC` | 1066 | 最久 1651 |

作法是把資料平均分給兩條相同的 **lane**。**偶數** subcarrier 走 lane 0, **奇數**走 lane 1。每條 lane 有自己的 y memory、`QHY`、FIFO、`MIMO_DET`、`LLR`、`DEINTER`、`LDPC_DEC` 和 QR memory。`CHE`、H memory 和 `QRD` 每個 frame 只用一次, 一份就夠, 兩條 lane 一起用。

分成兩份之後, 每筆可用的時間變成 2 倍, 也就是 52.5 和 2133 cycles, 就夠用了。

Subcarrier k 在 lane 裡的編號是 k / 2 (取整數)。例如 k = 37 是奇數, 走 lane 1, 編號是 18。反過來, lane 1 的編號 18 就是 k = 2 x 18 + 1 = 37。每條 lane 每個 symbol 處理前 **122 個**, 編號 0 到 121, 所以兩條共用 244 個 subcarrier。第 4 到 6 章都是講**一條 lane** 裡的模組, 那裡的 subcarrier 編號就是 lane 裡的編號。

### Memory

模組之間的 memory 都放在 `MIMO_RX`, 如下表。LLR memory 在 `DEINTER` 裡面, 所以 Fig. 1-4 沒有畫。

| Memory | 為什麼需要 | 大小 | 說明 |
|---|---|---:|---|
| **H memory** | 一個 pilot symbol 只能算出 **H** 的一個 column, 要等 4 個都到齊 | 73440 bits | [2.2](02_che.md#hardware-architecture) |
| **QR memory** | 每個 frame 只算一次, 要給 16 個資料 symbol 重複使用 | 110160 bits, 兩條 lane 各一半 | [3.2](03_qrd.md#hardware-architecture) |
| **y memory** | FIFO 滿的時候, 還沒處理的 **y** 要有地方放 | 每條 lane 16 筆 x 72 bits = 1152 bits | [3.2](03_qrd.md#hardware-architecture) |
| **FIFO** | `MIMO_DET` 每筆需要的時間不同, 後面的要先排隊 | 每條 lane 32 筆 x 87 bits = 2784 bits | [4.2](04_mimo_det.md#hardware-architecture) |
| **LLR memory** | 要先存滿一個 symbol, 才能換順序讀出來 | 每條 lane 2 x 1944 個 x 5 bits = 19440 bits | [5.2](05_llr.md#architecture-of-deinter) |

FIFO 的一筆是 `QHY` 的輸出 (80 bits) 和 subcarrier 編號 (7 bits)。**R** 不用放進 FIFO, 輪到這一筆時再從 QR memory 讀。FIFO 快滿時, `QHY` 先停下來, 還沒處理的 **y** 就留在 y memory。

`LDPC_DEC` 內部的 memory 寫在[第 6 章](06_ldpc.md#memory)。

### Frame Format

**Frame** 是固定的一組 OFDM symbol。如 Fig. 1-5 所示, 一個 frame 有 4 個 pilot symbol 和 16 個資料 symbol, 一個接一個送, 共 80 µs。送完之後馬上接下一個 frame, 中間沒有空檔。

Frame 決定的是**多久量一次 H**。我們假設通道在一個 frame 內不變, 所以前面 4 個 pilot symbol 算出的 **H**, 可以用在後面 16 個資料 symbol。下一個 frame 會重新送 pilot, 因為時間久了通道會改變, 舊的 **H** 就不準了。

長度是一種取捨。如果每個資料 symbol 都自己帶 4 個 pilot symbol, 5 個 symbol 只有 1 個是資料, 速率會少很多。如果一個 frame 放很多資料 symbol, 速率變高, 但是後面的 symbol 用到的 **H** 可能已經過期。

<div align="center">

![Fig. 1-5](fig/frame.svg)

**Fig. 1-5** Frame 格式, 每格是一個 4 µs 的 OFDM symbol

</div>

接著算一個資料 symbol 可以放多少 bits。兩個限制要一起考慮: subcarrier 的數量是固定的, 而 LDPC 的一個 **codeword** ([第 6 章](06_ldpc.md)的更正碼一次處理的單位) 固定是 648 bits, 不能只放一部分。

| 步驟 | 計算 | 結果 |
|:---:|---|---:|
| 1 | 256 個 subcarrier, 扣掉不使用的 255 | 255 個 |
| 2 | 每個 subcarrier 有 4 根 TX 天線, 每根一個符號, 每個符號 4 bits | 16 bits |
| 3 | 一個 symbol 最多可以放 255 x 16 | 4080 bits |
| 4 | 4080 / 648 = 6.3, 只能放整數個 codeword | **6 個** |
| 5 | 兩條 lane 平分 | 每條 3 個 |
| 6 | 一條 lane 的 bits, 3 x 648 | 1944 bits |
| 7 | 1944 / 16 = 121.5, 不是整數, 要用 122 個 subcarrier | **每條 122 個** |
| 8 | 兩條 lane 合計 | **244 個** |

所以 subcarrier 0 到 243 放資料, 244 到 254 這 11 個空著, TX 在上面補 0。每條 lane 的 122 個 subcarrier 可以放 1952 bits, 比 1944 多 8 bits, 也補 0, 這 8 bits 在每條 lane 最後一個 subcarrier 的後半。檢查一下: 沒有用到的 bits 是 11 x 16 + 2 x 8 = 192, 剛好等於 4080 - 6 x 648。

Codeword 裡不是每個 bit 都是真正的資料。**Code rate** 1/2 的意思是, 648 bits 之中有一半 (324 個) 是要傳的 **information bits**, 另一半是用來更正錯誤的檢查 bits。所以整個 frame 的資料速率是:

```math
R = \frac{16 \times 6 \times 324}{80\ \mu s} = 388.8\ \text{Mbps}
```

分母是整個 frame 的 80 µs, 包含 4 個 pilot symbol。Pilot 佔了 4 / 20 = 20% 的時間, 如果全部都是資料 symbol, 速率會是 486 Mbps。這就是量測通道的代價。

### Processing Units

前面出現了 frame、symbol、subcarrier 和 codeword 四種單位。它們的關係是:

```
frame (80 µs)         = 4 pilot symbols + 16 data symbols
data symbol (4 µs)    = 2 lanes x 122 subcarriers = 2 lanes x 3 codewords
subcarrier, 1 symbol  = 4 antennas x 4 bits = 16 bits
codeword              = 648 bits -> 324 information bits
```

Subcarrier 和 codeword 是**同一批 bits 的兩種分法**, 不是一個包含另一個。TX 把一條 lane 的 3 個 codeword 打散, 再放到 122 個 subcarrier 上, 所以一個 subcarrier 的 16 bits 會來自不同的 codeword ([5.1](05_llr.md#interleaving))。

硬體不會一個 cycle 收一個 codeword, 每個模組的輸入都只是一小塊。下表的「一次」是 `in_valid` 或 `out_valid` 為 high 的一個 cycle:

| 模組 | 一次輸入 | 一次輸出 | 做完一個單位 |
|---|---|---|---|
| `CHE` | 一個 pilot 的 **y**(k), 72 bits | **H**(k) 的一個 column, 72 bits | 一個 pilot symbol, 得到 255 個 column |
| `QRD` | **H**(k) 的一個 column, 72 bits | **R**(k) 或 **Q**<sup>H</sup>(k) 的一個 column, 72 bits | 一個 k, 輸入 4 次、輸出 8 次, 每 16 cycles 一個 |
| `QHY` | **Q**<sup>H</sup>(k) 的一個 column 和 **y**(k), 144 bits | 一個 k 的 **Q**<sup>H</sup>**y**, 80 bits | 一個 k, 輸入 4 次、輸出 1 次, 每 16 cycles 一個 |
| `MIMO_DET` | 一個 k 的 **Q**<sup>H</sup>**y** 和 **R**, 224 bits | 一個 k 的答案和 17 個距離, 135 bits | 一個 k, 時間不固定, SNR = 16 dB 時平均 22.4 cycles |
| `LLR` | `MIMO_DET` 的一次輸出, 135 bits | 一個 k 的 16 個 LLR, 80 bits | 一個 k, 每個 cycle 都可以收一個 |
| `DEINTER` | 一個 k 的 16 個 LLR, 80 bits | 一個 codeword 的 27 個 LLR, 135 bits | 一個 symbol, 輸入 122 次、輸出 3 x 24 次 |
| `LDPC_DEC` | 27 個 LLR, 135 bits | 27 個 information bits | 一個 codeword, 輸入 24 次、輸出 12 次, 最久 1651 cycles |

表中的 bits 只算資料, 不算 k 這類編號和控制訊號。Cycle 用各模組自己的 clock 計算, 見 [Clock Domains](07_integration.md#clock-domains)。從 `QHY` 開始, 都是指一條 lane 裡的模組。

把表從上往下看, 依照處理的單位可以分成三段:

1. **`CHE` 和 `QRD` 看 frame**: 一個 frame 只算一次 **H**、**Q** 和 **R**, 給 16 個資料 symbol 重複使用。
2. **`QHY`、`MIMO_DET` 和 `LLR` 看 subcarrier**: 每個 k 可以單獨解, 來一筆做一筆, 不用等別的 k。
3. **`DEINTER` 看 symbol, `LDPC_DEC` 看 codeword**: 一個 codeword 的 bits 分散在很多個 subcarrier, 所以 `DEINTER` 要等整個 symbol 到齊, 才能把 codeword 排回來。

所以從 `QHY` 開始, 模組的運算不需要知道 frame。硬體需要知道 frame 從哪裡開始 (`in_start`), 是為了分辨哪些 symbol 是 pilot、哪些是資料, 以及什麼時候換成新的 **H** 和雜訊大小。

### Number Format

硬體用固定的 bit 數存一個實數, 小數點的位置也固定, 這種表示法叫做 **fixed-point**。格式的寫法如下:

- **S3.5**: 有正負號 (signed, two's complement), 3 個整數 bits, 5 個小數 bits, 加上 sign bit 共 **9 bits**。
- **U1.6**: 沒有正負號 (unsigned), 1 個整數 bit, 6 個小數 bits, 共 **7 bits**。

最小的間隔叫做 1 個 **LSB** (Least Significant Bit)。例如 S3.5 的 1 LSB 是 1/32。

硬體裡存的其實是一個整數, 真正的值是這個整數乘上 1 LSB。以 S3.5 為例:

| 想存的值 | 乘以 32 | 捨入成整數 | 存的 bits | 實際的值 | 誤差 |
|:---:|:---:|:---:|:---:|:---:|:---:|
| 1.3 | 41.6 | 42 | `000101010` | 1.3125 | 0.4 LSB |
| -1.3 | -41.6 | -42 | `111010110` | -1.3125 | 0.4 LSB |

捨入到最近的整數, 誤差最多是 0.5 LSB。小數 bits 越多, 間隔越小, 誤差也越小, 但是加法器、乘法器和 memory 都會變大。決定位寬就是在這兩者之間取捨。

模組之間的訊號使用下面的格式。複數的實部和虛部各用一個:

| 訊號 | 格式 | Bits | 1 LSB | 範圍 |
|---|:---:|:---:|:---:|:---:|
| **y** | S3.5 | 9 | 1/32 | -8 ≤ v < 8 |
| **H** | S2.6 | 9 | 1/64 | -4 ≤ v < 4 |
| **R** | S2.6 | 9 | 1/64 | -4 ≤ v < 4 |
| **Q**<sup>H</sup> | S0.8 | 9 | 1/256 | -1 ≤ v < 1 |
| **Q**<sup>H</sup>**y** | S3.6 | 10 | 1/64 | -8 ≤ v < 8 |
| 最佳答案的距離 | U1.6 | 7 | 1/64 | 0 ≤ v < 2 |

這些格式是用 Python 模擬決定的, 測試的方法和結果寫在各章的 Word Length: [`CHE`](02_che.md#word-length)、[`QRD` 和 `QHY`](03_qrd.md#word-length)、[`MIMO_DET`](04_mimo_det.md#word-length)。程式放在 `02_fxp`。這個專案一開始的頻寬是 40 MHz, 各章的位寬模擬是在那時候做的。改成現在的 80 MHz 之後, 每個 subcarrier 的訊號特性相同, 所以沿用這些格式, 並用整個系統重新確認過 ([第 6 章](06_ldpc.md#64-specifications))。

輸出的值超出範圍時要**飽和** (saturate), 也就是輸出範圍內最接近的值, 不能讓高位的 bit 直接消失。例如 S3.5 要存 9.0, 飽和之後是 7.97 (255 / 32), 還算接近。如果只是把高位丟掉, 9 個 bit 會被看成 **-7.0**, 連正負號都錯。

這些範圍的前提是, 每根 TX 天線的資料符號能量是 1, **H** 每個值的平均能量也是 1。我們假設前面的電路已經把訊號調整到這個大小。

**Port 的寫法**: 複數分成 `_re` (實部) 和 `_im` (虛部) 兩個 port。表格的 `in_y_re [0:3]`、9 x 4, 代表 4 個 9-bit 的值。RTL 用 Verilog 寫, port 不能是 array, 所以多個值接成一條 bus, index 0 放在最低的 bits:

```verilog
input [35:0] in_y_re, // in_y_re [i] = in_y_re[9*i +: 9]
input [35:0] in_y_im,
```

有兩個 index 的 port 也一樣, 例如 4x4 的 `in_qh_re [r][c]` 是 `in_qh_re[9*(4*r + c) +: 9]`。內文和圖中把 `in_y_re` 和 `in_y_im` 合稱 `in_y`, 其他訊號也一樣。

### Allowed Error

RTL 的輸出不用和 Python 每個 bit 都相同, 只要誤差在規定以內, 所以內部的算法和位寬可以自己決定。標準答案叫做 **golden**, 由 Python 的浮點模型 (`01_sw/models`) 算出。

每個模組分開測試, 步驟是:

1. 輸入用前一個模組的 golden 結果, 先捨入成輸入的格式。RTL 和浮點模型用同一份輸入。
2. 浮點模型的輸出只限制在輸出格式的範圍內, 不做捨入。
3. RTL 的輸出減掉 golden, 再除以輸出格式的 1 LSB, 得到每個實數的誤差。實部和虛部分開算。

每個模組規定兩個數值:

- **最大誤差**: 所有輸出中, 誤差絕對值最大的一個。
- **平均誤差**: 所有輸出的誤差絕對值的平均。

就算內部的計算完全正確, 輸出時還是要捨入一次。這一次捨入的誤差平均分布在 0 到 0.5 LSB 之間, 所以最大是 0.5 LSB, 平均是 0.25 LSB。規定的上限比這個大, 其餘是留給模組內部計算的空間。測試資料用 SNR = 16 dB, 至少 30000 個 subcarrier **(待定)**。

### Input

每個 frame 開始時, `in_start` 會和第一個 y(0) 同時拉高一個 cycle。硬體從這裡開始數 symbol: 第 0 到 3 個是 pilot, 第 4 到 19 個是資料。

`in_valid` 為 high 時, 硬體從 `in_y` 收到一個 y(k), 裡面有 4 根天線的值, `in_k` 是它的 subcarrier 編號。每個 symbol 從 y(0) 依序送到 y(255), 共 256 個。其中 y(255) 會送進來, 但是不使用 (原因見 1.1 的 Pilot)。

FFT 每 12.5 ns 收進一個 sample, 所以輸出也不會比這個更快。輸入用 400 MHz 的 clock, 12.5 ns 是 **5 cycles**, 所以相鄰兩筆 `in_valid` 至少隔 5 cycles。一個 symbol 是 4 µs = 1600 cycles, 而 256 x 5 = 1280 cycles, 多出來的 320 cycles 就是 CP 的時間, 這段時間沒有新的資料。

天線的訊號會一直進來, 硬體**沒有辦法叫 FFT 停下來等**。如果來不及處理, 資料就會遺失。

### Output

輸出 LDPC 解碼後的 information bits。兩條 lane 各有一組輸出, 每組就是那條 lane 的 `LDPC_DEC` 的輸出, 詳細的規則在[第 6 章](06_ldpc.md)。

一個 codeword 有 324 個 information bits, 每個 cycle 輸出 27 個, 所以要連續 12 個 cycle。`out_ok` 告訴後面的電路, 這個 codeword 的檢查式有沒有全部成立。沒有成立時, 裡面一定還有錯誤的 bit, 通常會要求對方重傳。

## 1.3 I/O Specification

| Signal name | Direction | Bit width | Definition |
|---|---|:---:|---|
| `clk` | input | 1 | 400 MHz clock, 給所有的 `in_` 使用. |
| `clk_2x` | input | 1 | 800 MHz clock. |
| `clk_4x` | input | 1 | 1.6 GHz clock, 給所有的 `out_` 使用. |
| `rst_n` | input | 1 | Asynchronous active-low reset. |
| `in_start` | input | 1 | 每個 frame 的第一個 y(0) 為 high. |
| `in_valid` | input | 1 | `in_k` 和 `in_y` 有效時為 high. |
| `in_k` | input | 8 | Subcarrier 編號, 範圍 [0, 255]. |
| `in_y_re [0:3]` | input | 9 x 4 | y(k) 的實部, index 是 RX 天線編號, S3.5. |
| `in_y_im [0:3]` | input | 9 x 4 | y(k) 的虛部, S3.5. |
| `in_margin` | input | 7 | 2σ², U1.6, 見[第 4 章](04_mimo_det.md#second-distance). |
| `in_inv_n0` | input | 5 | 1 / σ², U5.0, 見[第 5 章](05_llr.md#llr-calculation). |
| `out_valid [0:1]` | output | 1 x 2 | 同一條 lane 的其他 output 有效時為 high。Index 是 lane 編號, 下面三個也一樣. |
| `out_cw [0:1]` | output | 2 x 2 | Codeword 在 lane 裡的編號, 範圍 [0, 2]. |
| `out_bits [0:1]` | output | 27 x 2 | Information bits, 一個 codeword 分 12 次輸出. |
| `out_ok [0:1]` | output | 1 x 2 | 這個 codeword 的檢查式全部成立時為 high. |

## 1.4 Specifications

1. Top module name: `MIMO_RX`。
2. Reset 是 **asynchronous**、**active-low**。Reset 後所有輸出都要是 **0**。
3. `in_start` 只在每個 frame 的第一個 y(0) 為 high, 長度 **1 cycle**, 此時 `in_valid` 也是 high。
4. `in_valid` 為 low 時, `in_k` 和 `in_y` 是 **unknown**, 不能使用。
5. 每個 symbol 的 `in_valid` 總共 high **256 cycles**, `in_k` 依序從 0 到 255。
6. 相鄰兩筆 `in_valid` 至少隔 **5 cycles**, 也可能隔更久, 但是 256 筆一定會在下一個 symbol 開始前送完。
7. `in_k` = **255** 的 `in_y` 不能影響輸出結果。
8. 相鄰兩個 symbol 的 y(0) 間隔 **4 µs**, frame 和 frame 之間也一樣, 沒有額外的空檔。
9. 沒有 `in_ready` 訊號。硬體平均每 **4 µs** 要處理完一個 symbol, 連續輸入多個 frame 時**不能遺失資料**。
10. `in_margin` 和 `in_inv_n0` 只在每個 frame 的第一個**資料** y(0) 有效, 硬體在那個 cycle 記下來, 用在整個 frame。其他時候是 **unknown**。
11. 三個 clock 由同一個來源產生, `clk` 的 rising edge 要和另外兩個的 rising edge 對齊。
12. 輸出的順序和時間見 [6.4](06_ldpc.md#64-specifications), 兩條 lane 各自照 `LDPC_DEC` 的規則輸出, 不會互相等。

## 1.5 Block Diagram

<div align="center">

![Fig. 1-6](fig/block.svg)

**Fig. 1-6** 測試環境

</div>

## 1.6 Sample Waveform

**Input waveform**: 一個 frame 的開頭, FFT 用最快的速度送, 每 5 cycles 一筆。斜線代表 unknown, 灰字的 255 不使用。

<div align="center">

![Fig. 1-7](fig/input_wave.svg)

**Fig. 1-7** 每 5 cycles 一筆的輸入

</div>

**Input waveform (有空檔)**: 兩筆之間也可能隔超過 5 cycles, 硬體也要能正確接收 (規則 6)。

<div align="center">

![Fig. 1-8](fig/input_wave_gap.svg)

**Fig. 1-8** 間隔不固定的輸入

</div>

## 1.7 Note

還沒決定的項目:

| 項目 | 目前的建議 | 說明 |
|---|---|---|
| 資料 symbol 數 | 16 | 越多速率越高, 但通道會隨時間改變, 太長 **H** 會過期 |
| 測試資料的數量 | 至少 30000 個 subcarrier | 太少的話, 平均誤差會不穩定 |
| 雜訊的能量 σ² | `in_margin` 和 `in_inv_n0` 由外部提供 | 之後也可以在硬體裡用 pilot 估計 |
| Clock | 400、800 和 1600 MHz | 400 MHz 是取樣速度 80 MHz 的 5 倍, 三個 clock 由同一個來源產生。還沒有合成 |

---

[目錄](SPEC.md) | 下一章: [Chapter 2. Channel Estimation](02_che.md)
