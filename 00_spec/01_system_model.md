[目錄](SPEC.md) | 下一章: [Chapter 2. System Architecture](02_architecture.md)

# Chapter 1. System Model

本章定義傳輸系統的數學模型: 傳送端送出的訊號、通道的作用, 以及接收端得到的訊號。內容依照資料由傳送端 (TX) 到接收端 (RX) 所需的觀念依序說明, 最後定義 frame 格式和資料速率。本章不涉及硬體, 硬體架構見[第 2 章](02_architecture.md)。

本文件處理的是 **baseband** 訊號, 即尚未搬移到高頻載波, 或已由載波還原的訊號。

## 1.1 Symbol and 16-PSK

無線傳輸的載波是弦波, 傳送端以改變弦波的**振幅**和**相位**來傳遞資訊。這兩個量可以用一個**複數**表示: 複數的長度是振幅, 角度是相位。因此本文件的訊號都是複數, 在硬體中各以實部和虛部兩個值表示。

數位調變將固定數目的 bits 對應到一個複數, 這個複數稱為**符號** (symbol)。為避免與 1.5 節的 OFDM symbol 混淆, 本文件以「符號」專指這個複數。本系統採用 **16-PSK** (Phase Shift Keying), 共有 16 個符號, 如 Fig. 1-1 所示。所有符號的長度都是 1, 角度的間隔是 360 / 16 = 22.5 度:

```math
x = \cos(22.5^{\circ} \times s) + j\,\sin(22.5^{\circ} \times s), \qquad s = 0, 1, \dots, 15
```

16 個符號可以區分 4 個 bits 的所有組合, 因此每個符號帶 **4 bits**。例如 bits 0010 對應到 s = 3, 角度是 67.5 度。

<div align="center">

![Fig. 1-1](fig/psk16.svg)

**Fig. 1-1** 16-PSK 的 16 個符號, 橘色是 s = 3, 帶的 bit 是 0010

</div>

Bits 和符號之間採用 **Gray code** 對應, 也就是相鄰的兩個符號只相差 1 個 bit。雜訊造成的誤判大多發生在相鄰的符號, 採用 Gray code 時, 這種誤判只產生 1 個 bit 的錯誤。若改用二進位順序, s = 7 (0111) 誤判為 s = 8 (1000) 時, 4 個 bits 全部錯誤。編號 s 的 Gray code 是 `s ^ (s >> 1)`。例如 s = 3 (0011) 右移一位是 0001, XOR 的結果是 0010。

符號的長度固定為 1, 因此乘上一個符號等於旋轉, 而且只有 16 種角度。這個性質使硬體不需要一般的乘法器, 詳見[第 5 章](05_mimo_det.md#hardware-architecture)。

## 1.2 Bandwidth

無線訊號佔用的頻率範圍寬度稱為**頻寬** (bandwidth)。例如 Wi-Fi 的一個 80 MHz 頻道佔用 5170 MHz 到 5250 MHz。在其他條件相同時, 頻寬越大, 資料速率越高。

本系統的頻寬是 **80 MHz**, 參考 IEEE 802.11ac (Wi-Fi 5) 的 80 MHz 模式, 該模式同樣使用 256 點的 FFT。本系統只參考其頻寬和時間參數, 與該標準不相容, 例如調變方式採用 16-PSK。

頻寬決定取樣的速率。表示 80 MHz 的 baseband 訊號, 每秒需要 80M 個複數 sample, 因此 sample 的間隔是 **12.5 ns**。

> **Note**: 80 MHz 是訊號的取樣速率, 與硬體的 clock 是兩個獨立的參數。

## 1.3 MIMO

MIMO (Multiple-Input Multiple-Output) 使用多根天線, 在相同的頻寬內同時傳送不同的資料, 以提高資料速率。本系統是 4x4 MIMO, 有 4 根 TX 天線和 4 根 RX 天線。

4 根 TX 天線同時送出符號 x0 到 x3, 每個符號帶 4 bits, 合計 **16 bits**。這 4 個符號經過通道後互相疊加, 因此每根 RX 天線收到的都是 4 個符號的線性組合, 如 Fig. 1-2 所示。圖中以 y0 為例, 4 種顏色分別代表 4 根 TX 天線到 RX 天線 0 的訊號。

<div align="center">

![Fig. 1-2](fig/mimo.svg)

**Fig. 1-2** 4x4 MIMO 通道

</div>

令 h 為各路徑的複數增益, n 為雜訊 (定義見 1.4 節), 則 y0 為:

```math
y_0 = h_{00}x_0 + h_{01}x_1 + h_{02}x_2 + h_{03}x_3 + n_0
```

將 4 根 RX 天線的式子寫成矩陣形式:

```math
\mathbf{y} = \mathbf{H}\mathbf{x} + \mathbf{n}
```

接收機的目的是由 **y** 求出 **x**。未知數有 4 個, 因此必須同時使用 4 根 RX 天線的值。

以 2 根 TX 天線、2 根 RX 天線、沒有雜訊且通道為實數的情況為例:

```math
\mathbf{H} = \begin{bmatrix} 3 & 1 \\ 4 & 2 \end{bmatrix}, \qquad \mathbf{x} = \begin{bmatrix} 1 \\ -1 \end{bmatrix}, \qquad \mathbf{y} = \mathbf{H}\mathbf{x} = \begin{bmatrix} 3 \times 1 + 1 \times (-1) \\ 4 \times 1 + 2 \times (-1) \end{bmatrix} = \begin{bmatrix} 2 \\ 2 \end{bmatrix}
```

只使用第一根 RX 天線時, 滿足 3 x0 + x1 = 2 的解不只一組, 例如 (1, -1) 和 (0, 2)。加入第二根 RX 天線的式子後, 唯一的解是 (1, -1)。[第 4 章](04_qrd.md#a-small-example)以相同的例子說明求解的方法。

各天線的位置不同, 對應的路徑長度和反射也不同, 因此 **H** 的 16 個值互不相同。若兩根 RX 天線的式子接近線性相依, 可用的資訊會減少, 雜訊對解的影響變大, 這種情況稱為通道的條件不佳 (ill-conditioned)。

## 1.4 Noise and SNR

1.3 節的 **n** 是接收電路的雜訊。雜訊是隨機的, 只能以統計量描述。**σ²** 定義為一根 RX 天線的雜訊平均能量, 即複數長度平方的平均值。

**SNR** (Signal-to-Noise Ratio) 是訊號和雜訊的能量比。本文件定義為 4 根 TX 天線的總能量除以一根 RX 天線的 σ²。每個符號的能量是 1, 因此總能量是 4:

```math
\text{SNR} = \frac{4}{\sigma^2}, \qquad \text{SNR (dB)} = 10 \log_{10} \frac{4}{\sigma^2}
```

能量比的範圍很大, 通常以 **dB** 表示。增加 10 dB 是 10 倍, 增加 3 dB 約是 2 倍。本系統的工作點在 16 dB 附近, 雜訊能量約是 4 根 TX 天線總能量的 1/40:

| SNR | 4 / σ² | σ² |
|:---:|:---:|:---:|
| 15 dB | 31.6 | 0.1265 |
| **16 dB** | **39.8** | **0.1005** |
| 16.5 dB | 44.7 | 0.0895 |
| 20 dB | 100 | 0.0400 |

後續章節以「所需的 SNR 增加量」比較不同設計的效能損失。增加 0.1 dB 表示要達到相同的錯誤率, 訊號能量必須提高 0.1 dB。這個數值越小, 損失越小。

## 1.5 OFDM

訊號經由長度不同的多條路徑到達接收端, 這種現象稱為**多路徑** (multipath)。比最短路徑晚到的訊號, 以下稱為**回音**。本系統的通道模型中, 最長的回音延遲 188 ns, 相當於 15 個 sample。若直接以 12.5 ns 的間隔依序傳送符號, 每個符號都會與前 15 個符號的回音重疊。

OFDM (Orthogonal Frequency-Division Multiplexing) 以**延長符號的時間並同時傳送多個符號**的方式處理這個問題。80 MHz 的頻寬分成 256 個子頻道, 每個子頻道稱為一個 **subcarrier**, 寬度是 80 MHz / 256 = 312.5 kHz。每根 TX 天線在每個 subcarrier 上各傳送一個符號, 持續時間是 3.2 µs。所有 subcarrier 同時傳送的一組符號稱為一個 **OFDM symbol**。

接收端收到的回音分為兩種, 處理方式不同:

- **前一個 OFDM symbol 的回音**: 帶有不同的資料, 對目前的 OFDM symbol 是干擾。每個 OFDM symbol 之前加入 **CP** (Cyclic Prefix), 使這種回音落在 CP 內, 由接收端移除, 詳見 [Cyclic Prefix](#cyclic-prefix)。
- **目前的 OFDM symbol 本身的回音**: 帶有相同的資料, 不需要移除, 其影響包含在通道 h 之中。

第二種回音可以併入 h 的理由如下。一個 subcarrier 的訊號是固定頻率的弦波, 其回音是延遲且衰減的同一個弦波。相同頻率的弦波相加, 結果**仍然是該頻率的弦波**, 只有振幅和相位改變, 等於乘上一個複數。令第 l 條路徑延遲 l 個 sample, 增益為 g<sub>l</sub>, 則 subcarrier k 的通道是:

```math
h(k) = \sum_{l=0}^{15} g_l\, e^{-j 2\pi k l / 256}
```

不論路徑有幾條, 一對天線在一個 subcarrier 上的通道都是一個複數, 4 x 4 對天線構成一個 4x4 矩陣。因此 MIMO 的式子對每個 subcarrier k 分別成立:

```math
\mathbf{y}(k) = \mathbf{H}(k)\,\mathbf{x}(k) + \mathbf{n}(k), \qquad k = 0, 1, \dots, 254
```

各 subcarrier 之間沒有干擾, 可以**獨立求解**。Subcarrier 255 不使用, 原因見 [1.6](#16-pilot)。

每個 subcarrier 每次傳送 4 個符號, 即 **x**(k) 的 4 個值, 每個符號 4 bits, 合計 **16 bits**。

### Cyclic Prefix

TX 經由 IFFT 將一個 OFDM symbol 的 256 個 subcarrier 轉換為 256 個 sample。若各組 sample 之間沒有間隔, 回音會造成兩種干擾:

- **ISI** (Inter-Symbol Interference): 前一組的回音與目前這一組的開頭重疊。
- **ICI** (Inter-Carrier Interference): 目前這一組的回音晚到, 在 256 個 sample 的 FFT 範圍內缺少開頭的部分, 不是完整的弦波。經過 FFT 之後, 其能量會擴散到其他 subcarrier。

CP 是將 256 個 sample 的最後 64 個複製到最前面, 同時消除這兩種干擾:

- **消除 ISI**: 前一組的回音只落在 CP 內, 接收端移除 CP 之後不受影響。
- **消除 ICI**: CP 的內容與該組的結尾相同, 因此延遲後的弦波在 FFT 範圍內仍然完整。

以數學表示, 通道對訊號的作用是 linear convolution。CP 不短於最長的回音時, 接收端保留的 256 個 sample 等於訊號和通道的 **circular convolution**。Circular convolution 經過 FFT 之後, 成為各 subcarrier 的乘法, 即 **y**(k) = **H**(k) **x**(k) + **n**(k)。

加入 CP 之後, 一個 OFDM symbol 共有 320 個 sample, 長度是:

```math
T_{sym} = \frac{256 + 64}{80\ \text{MHz}} = 4\ \mu s
```

CP 不帶新的資料, 佔傳輸時間的 64 / 320 = 20%。CP 所需的長度由回音決定, 與 OFDM symbol 的長度無關, 因此延長 OFDM symbol 可以降低 CP 所佔的比例。

### Conditions for One-Tap Equalization

在單一天線的系統中, y(k) = h(k) x(k) + n(k), 將 y(k) 除以 h(k) 即可估計 x(k)。這種每個 subcarrier 只使用一個係數的方法稱為 **one-tap equalizer**, 成立的條件如下:

| 條件 | 不成立時 | 本系統 |
|---|---|---|
| CP 不短於最長的回音 | ISI 和 ICI | CP 是 800 ns, 最長的回音是 188 ns, 成立 |
| 通道在一個 OFDM symbol 內不變 | ICI | 通道模型在一個 frame 內不變, 成立 |
| TX 和 RX 的載波頻率相同 | ICI | 假設由前端的同步電路處理 |
| FFT 的起始位置正確 | 起始位置過晚時包含下一組的 sample, 造成 ISI 和 ICI | 假設由前端的同步電路處理 |

4x4 MIMO 的條件相同, 其中 h(k) 換成矩陣 **H**(k)。上述條件只保證**不同 subcarrier 之間**沒有干擾。在同一個 subcarrier 內, 4 根 TX 天線的符號仍然互相疊加, 由[第 4 章](04_qrd.md)和[第 5 章](05_mimo_det.md)的方法分離。

### Parameters

OFDM 的參數如下:

| 參數 | 數值 | 來源 |
|---|---|---|
| Bandwidth | 80 MHz | 參考 802.11ac 的 80 MHz 模式 |
| Sample 間隔 | 12.5 ns | 1 / 80 MHz |
| FFT 點數 | 256 | 參考 802.11ac 的 80 MHz 模式 |
| Subcarrier 寬度 | 312.5 kHz | 80 MHz / 256 |
| 資料部分的長度 | 3.2 µs | 256 x 12.5 ns |
| CP 長度 | 0.8 µs | 64 x 12.5 ns |
| OFDM symbol 長度 | 4 µs | 3.2 µs + 0.8 µs |

接收端的每根天線各自移除 CP, 再進行 256 點的 FFT, 得到 256 個 subcarrier 的複數值。4 根天線的結果構成一個 4 x 256 的陣列, 如 Fig. 1-3 所示。陣列的一個 column 是 **y**(k), 即接收機的輸入。

<div align="center">

![Fig. 1-3](fig/ofdm.svg)

**Fig. 1-3** 4 根天線的 FFT 輸出

</div>

## 1.6 Pilot

由 **y** 求出 **x** 必須先知道 **H**。**H** 由傳輸環境決定, 接收端事先不知道, 必須經由量測得到。

量測的方法是由 TX 在資料之前傳送**內容事先約定的符號**, 稱為 **pilot**。TX 和 RX 都知道 pilot 的值, 因此 pilot 不帶資料, 只用於估計 **H**。

以單一天線、沒有雜訊的情況為例:

1. 約定 pilot 的值是 2。TX 送出 2, RX 收到 1。
2. RX 計算通道 h = 1 / 2 = **0.5**。
3. TX 送出資料, RX 收到 -0.5。
4. RX 以估計的 h 還原資料: x = -0.5 / 0.5 = **-1**。

Pilot 和資料的差別如下:

| | Pilot | 資料 |
|---|---|---|
| 內容 | 事先約定, RX 已知 | RX 未知 |
| Information bits | 沒有 | 有 |
| 用途 | 估計 **H** | 傳送 bits |

用來傳送 pilot 的 OFDM symbol 稱為 **pilot symbol**, 用來傳送資料的稱為**資料 symbol**。包含 4 根天線和雜訊的完整方法見[第 3 章](03_che.md)。

Pilot symbol 只在**偶數**的 subcarrier 放置 pilot。相鄰 subcarrier 的通道相近, 因此奇數 subcarrier 的通道以左右兩側的平均估計, 例如 k = 253 的通道是 k = 252 和 254 的平均。Subcarrier 255 的右側沒有 pilot, 無法以這種方式估計, 因此 **subcarrier 255 不使用**。可用的 subcarrier 是 0 到 254, 共 255 個。

## 1.7 Error Correction Code

雜訊使接收端對部分 bits 的判斷發生錯誤。更正碼在傳送前加入額外的 bits, 使接收端能夠更正這些錯誤。本系統採用 **LDPC** (Low-Density Parity-Check) code, 解碼的方法見[第 7 章](07_ldpc.md)。

| 名詞 | 定義 | 本系統 |
|---|---|:---:|
| **Information bits** | 要傳送的資料 | 每個 codeword 324 bits |
| **檢查 bits** (parity bits) | 由 information bits 計算, 用於更正錯誤 | 每個 codeword 324 bits |
| **Codeword** | Information bits 和檢查 bits 的組合, 是編碼和解碼的單位 | 648 bits |
| **Code rate** | Information bits 佔 codeword 的比例 | 1/2 |

經過編碼的 bits 稱為 **coded bits**。第 1.5 節中每個 subcarrier 的 16 bits 是 coded bits, 其中 information bits 平均佔一半。

系統的錯誤率以兩個指標表示:

- **BER** (Bit Error Rate): 錯誤的 bits 佔所有 bits 的比例。
- **FER** (Frame Error Rate): 解碼後仍有錯誤的 codeword 佔所有 codeword 的比例。此處的 frame 依照慣例是指 codeword, 與 1.8 節的 frame 不同。

## 1.8 Frame Format

一個 **frame** 由 4 個 pilot symbol 和 16 個資料 symbol 依序組成, 長度是 80 µs, 如 Fig. 1-4 所示。各 frame 連續傳送, 之間沒有間隔。

<div align="center">

![Fig. 1-4](fig/frame.svg)

**Fig. 1-4** Frame 格式, 每格是一個 4 µs 的 OFDM symbol

</div>

Frame 是**通道估計的週期**。本系統假設通道在一個 frame 內不變, 因此由 4 個 pilot symbol 估計的 **H** 適用於同一個 frame 的 16 個資料 symbol。通道會隨時間改變, 因此每個 frame 重新傳送 pilot 並更新 **H**。

資料 symbol 的數目是資料速率和估計準確度之間的取捨。數目越少, pilot 所佔的時間比例越高, 資料速率越低。數目越多, 資料速率越高, 但是 **H** 的使用時間越長, 與實際通道的差異越大。

### Capacity of a Data Symbol

一個資料 symbol 的容量由兩個條件決定: 可用的 subcarrier 數目固定, 而且只能放置整數個 codeword。此外, 硬體將 subcarrier 分為偶數和奇數兩組平行處理, 每一組稱為一條 **lane** (見 [2.3](02_architecture.md#23-two-lanes)), 因此 codeword 平均分配到兩條 lane。推導如下:

| 步驟 | 計算 | 結果 |
|:---:|---|---:|
| 1 | 256 個 subcarrier, 扣除不使用的 255 | 255 個 |
| 2 | 每個 subcarrier 有 4 根 TX 天線, 每根一個符號, 每個符號 4 bits | 16 bits |
| 3 | 一個 symbol 的容量, 255 x 16 | 4080 bits |
| 4 | 4080 / 648 = 6.3, 取整數個 codeword | **6 個** |
| 5 | 平均分配到兩條 lane | 每條 3 個 |
| 6 | 一條 lane 的 bits, 3 x 648 | 1944 bits |
| 7 | 1944 / 16 = 121.5, 進位為整數個 subcarrier | **每條 122 個** |
| 8 | 兩條 lane 合計 | **244 個** |

因此 subcarrier 0 到 243 放置資料, 244 到 254 共 11 個不放置資料, 由 TX 補 0。每條 lane 的 122 個 subcarrier 容量是 1952 bits, 比 1944 bits 多出 8 bits, 位於該 lane 最後一個 subcarrier 的後半, 同樣補 0。未使用的 bits 共 11 x 16 + 2 x 8 = 192, 等於 4080 - 6 x 648。

Subcarrier k 屬於 lane (k mod 2), 在 lane 內的編號是 k / 2 取整數, 範圍 0 到 121。例如 k = 37 屬於 lane 1, 編號是 18; 反之, lane 1 的編號 18 對應到 k = 2 x 18 + 1 = 37。

### Data Rate

一個 frame 有 16 個資料 symbol, 每個 symbol 有 6 個 codeword, 每個 codeword 有 324 個 information bits, 因此資料速率是:

```math
R = \frac{16 \times 6 \times 324}{80\ \mu s} = 388.8\ \text{Mbps}
```

其中 80 µs 包含 4 個 pilot symbol, 佔 frame 的 4 / 20 = 20%。不計 pilot 時的速率是 486 Mbps, 兩者的差異是通道估計的成本。

## 1.9 Interleaving

相鄰 subcarrier 的通道相近, 因此通道不佳時, 通常是**連續多個** subcarrier 同時受影響, 其中的 bits 都不可靠。更正碼對分散的錯誤有較好的更正能力, 因此 TX 在編碼之後改變 bits 的順序, 使同一個 codeword 的 bits 分散到不同的 subcarrier。這個步驟稱為 **interleaving**, 接收端的反向步驟稱為 **deinterleaving**。

一條 lane 的 3 個 codeword 共 1944 bits, 一起進行 interleaving。第 i 個 bit (i = 0 到 1943) 配置到位置 p:

```math
p = (1201 \times i) \bmod 1944
```

位置 p 對應到 lane 內的 subcarrier ⌊p / 16⌋、TX 天線 ⌊(p mod 16) / 4⌋, 以及該符號的第 (p mod 4) 個 bit, 第 0 個是 MSB。Codeword 0 的前 8 個 bits 的位置如下, 相鄰的 bits 至少間隔 46 個 subcarrier:

| i | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
|---|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|
| 位置 p | 0 | 1201 | 458 | 1659 | 916 | 173 | 1374 | 631 |
| Subcarrier | 0 | 75 | 28 | 103 | 57 | 10 | 85 | 39 |

係數 1201 的選擇依據如下:

- **一對一對應**: 1201 與 1944 互質, 因此 1944 個 i 對應到 1944 個不同的 p。若選用 1200, 兩者有公因數 24, 不同的 i 會對應到相同的位置。
- **分布均勻**: 1201 / 1944 = 0.618, 接近黃金比例。以黃金比例為間隔時, 任意連續數個 i 的位置都均勻分散。
- **運算簡單**: i 增加 1 時, p 增加 1201, 超過 1944 時減去 1944。硬體只需要加法器, 不需要對照表。

Fig. 1-5 以 subcarrier 20 到 32 的通道不佳為例, 比較 codeword 0 受到的影響。

<div align="center">

![Fig. 1-5](fig/interleave.svg)

**Fig. 1-5** Codeword 0 的位置, 每 27 個 bits 以一條藍線表示

</div>

- **沒有 interleaving**: codeword 0 的 648 bits 集中在 subcarrier 0 到 40, 其中 208 bits 位於通道不佳的範圍, 佔 32%, 解碼很可能失敗。
- **有 interleaving**: 648 bits 平均分布在 122 個 subcarrier, 只有 70 bits 受影響, 佔 11%。

受影響的 bits 總數相同, 但是由 3 個 codeword 平均分擔, 而且在每個 codeword 內不連續, 因此 3 個 codeword 都可能正確解碼。

## 1.10 Summary

TX 對每個資料 symbol 依序進行 LDPC 編碼、interleaving、16-PSK 對應、IFFT 和加入 CP。訊號經過通道之後, RX 移除 CP 並進行 FFT, 得到每個 subcarrier 的 **y**(k)。後續章節的接收機由 **y**(k) 還原 information bits:

| 已知 | 未知 | 求解的章節 |
|---|---|:---:|
| Pilot symbol 的 **y**(k) 和 pilot 的值 | **H**(k) | [3](03_che.md) |
| 資料 symbol 的 **y**(k) 和 **H**(k) | **x**(k) 和每個 bit 的可信程度 | [4](04_qrd.md)、[5](05_mimo_det.md)、[6](06_llr.md) |
| 每個 coded bit 的可信程度 | Information bits | [7](07_ldpc.md) |

---

[目錄](SPEC.md) | 下一章: [Chapter 2. System Architecture](02_architecture.md)
