# 4x4 MIMO-OFDM Baseband Receiver

一個 4x4 MIMO-OFDM 接收機的硬體設計, 從 FFT 的輸出開始, 到還原出 information bits 為止。內容包含 Python 浮點模型、定點分析、教學式的規格文件, 和 Verilog RTL。

<div align="center">

![System architecture](00_spec/fig/system.svg)

</div>

接收機用 pilot 量出通道 (`CHE`), 把通道矩陣分解成容易解的形式 (`QRD`、`QHY`), 找出最可能的符號和每個 bit 的可信程度 (`MIMO_DET`、`LLR`), 最後還原 bit 的順序並更正錯誤 (`DEINTER`、`LDPC_DEC`)。

## 系統規格

| 項目 | 數值 |
|---|---|
| 天線 | 4 TX x 4 RX |
| 調變 | 16-PSK |
| 頻寬, FFT | 80 MHz, 256 點 |
| OFDM symbol | 4 µs, 包含 0.8 µs 的 CP |
| Frame | 4 個 pilot symbol + 16 個資料 symbol, 80 µs |
| 更正碼 | IEEE 802.11n 的 LDPC, 648 bits, rate 1/2 |
| 資料速率 | 388.8 Mbps |
| 錯誤率的目標 | SNR = 16.5 dB 時, codeword 的錯誤率不超過 1% |
| Clock | 400 MHz、800 MHz、1.6 GHz |

頻寬和 symbol 的時間參考 IEEE 802.11ac 的 80 MHz 模式, 但是和 802.11ac 不相容。

## 目前的狀態

| 階段 | 狀態 |
|---|---|
| 規格文件 | 完成 |
| Python 浮點模型 | 完成, FER = 1% 需要 15.1 dB |
| 定點分析 | 完成, 所有介面的位寬都已決定 |
| RTL 和 testbench | 7 個模組和 top module 都通過 RTL 模擬 |
| 合成和 gate-level 模擬 | 合成後三個 clock 都符合 setup, 1 個 frame 的 gate-level 模擬通過 |
| Layout | **還沒有做** |

RTL 模擬中, SNR = 16.5 dB 的 2112 個 codeword 全部解對。從一個資料 symbol 的最後一個輸入到最後一筆 information bits, 最多 3.14 µs。

## 從哪裡開始看

[`00_spec/SPEC.md`](00_spec/SPEC.md) 是規格的目錄, 同時也是教學文件, 不需要先懂通訊。每章從觀念開始講, 附上可以自己驗算的例子, 再說明硬體架構和規則。

| 資料夾 | 內容 |
|---|---|
| [`00_spec`](00_spec/SPEC.md) | 規格文件和圖 |
| `01_sw` | 浮點模型。`models` 是接收機的演算法, `run` 是各種模擬, `gen` 產生 RTL 的測試輸入 |
| `02_fxp` | 定點分析: 決定每個訊號要用幾個 bits |
| `03_hw` | RTL 和 testbench, 一個模組一個資料夾 |
| `08_drawio` | 可以編輯的硬體架構圖 |
| `09_html` | 說明用的簡報, 用瀏覽器打開 |

`03_hw` 裡每個模組的資料夾結構相同:

| 資料夾 | 內容 |
|---|---|
| `00_TESTBED` | Testbench。`PATTERN.sv` 產生輸入和檢查輸出, `src` 放輸入的 hex 檔 |
| `01_RTL` | RTL 和 RTL 模擬的指令 |
| `02_SYN`、`03_GATE` | 合成和 gate-level 模擬。這裡只放 RTL 的檔案清單, 和製程有關的檔案不公開 |

## 怎麼執行

**Python 模型**: 需要 Python 3.10, NumPy 和 Matplotlib。

```bash
cd 01_sw
python tests/test_system.py     # 檢查模型
python run/run_system.py        # 整個系統的 FER, 約 1 分鐘
```

**定點分析**: 例如 LLR 的位寬。

```bash
cd 02_fxp
python run/sweep_llr.py         # 約 15 秒
```

結果的圖在各自的 `results/fig`, 數字在 `results/csv`。

**RTL 模擬**: 需要 Synopsys VCS 和 Verdi 的 FSDB 函式庫。以整個接收機為例:

```bash
cd 03_hw/MIMO_RX/01_RTL
sh 01_run
```

其他模組的作法相同。輸入的 hex 檔都已經在 repo 裡, 只有 `LDPC_DEC` 的檔案太大, 第一次要先產生:

```bash
cd 01_sw
python gen/gen_ldpc.py
```

SRAM 預設用行為模型 (`SRAM_512X45.v`、`SRAM_16X96.v`), 不需要製程的檔案。
