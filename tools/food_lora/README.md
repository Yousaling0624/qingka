# 中餐营养 LoRA 训练指南：Qwen3.5-2B + Google Colab

给轻卡（QingKa）训一个「懂中餐」的 Qwen3.5-2B LoRA。本目录包含：

| 文件 | 用途 |
|---|---|
| `train_qwen35_food_lora.ipynb` | **Colab 训练笔记本**（安装 → 数据 → 训练 → 评测 → 导出 → 推理） |
| `train_remote.py` | 无笔记本的 CLI 训练脚本（参数同笔记本，仅 warmup 用固定 5 步而非比例 3%；在 VM 内打印 `[QK]` 进度并保存评测报告，已在 T4 实测跑通） |
| `build_dataset.py` | 从 `assets/seed_foods.json` 生成文本训练集（复用 `ai_service.dart` 的原始系统提示词） |
| `build_vision_dataset.py` | 把「照片 + 菜品营养 CSV」转成视觉训练集（照片识别 JSON 契约） |
| `auto_label.py` | 用强 VLM（OpenAI 兼容接口）预标注照片，输出 `vision_labels.auto.csv` + `review_queue.csv` + `raw/` |
| `auto_label_colab.ipynb` | **Colab 一键自动标注笔记本**（抽 ChineseFoodNet 子集 → DeepSeek V4.1 Flash 标注 → 生成训练集 → 存 Drive） |
| `train_remote_vision.py` | 视觉模式的 CLI 训练脚本（`colab exec` 跑 `FastVisionModel` 视觉 LoRA + 基座/微调对比评测，结尾打包 `artifacts.zip`；`--language-only-lora` / `QK_LANGUAGE_ONLY_LORA=1` 可只训语言层） |
| `export_vision_text_lora.py` | 从视觉 LoRA 的 PEFT safetensors 提取语言层，转成可叠加到原版 2B 主力档的外置 GGUF LoRA（约 33 MB，纯标准库过滤 + llama.cpp 转换） |
| `fetch_chinesefoodnet.py` | 免 Kaggle 账号按类别从 ChineseFoodNet 抽取子集（HTTP Range 读 zip 索引，只下需要的图） |
| `chinesefoodnet_classes.json` | ChineseFoodNet 208 类的编号 ↔ 中文/英文菜名对照表 |
| `eval_utils.py` | 评测打分（JSON 合法率、schema、热量误差、菜名/单位/`meal_type` 等；视觉任务按 `dishes` 评分：菜名命中、菜品数、分类、克数/热量/营养素误差） |
| `vision_labels.example.csv` | 视觉数据 CSV 模板 |
| `test_*.py` | 上述脚本的单元测试（仅标准库） |

> 本目录的 Python 代码已通过单元测试（`python -m unittest discover -s tools/food_lora`）；**已在 Colab 免费版 T4 上完整跑通过首轮训练与评测**（结果见第 5 节「首轮真实训练结果」），其中 text 模式由 `tools/food_lora/train_remote.py` 通过 Colab CLI 在 T4 上实测完成。

---

## 0. 先想清楚：你要的是哪一种「中餐 LoRA」

Qwen3.5-2B 本身就是中文优先的模型，**不需要再训「中文语言」LoRA**。对轻卡真正有价值的是**中餐领域 LoRA**，分两条线：

| | A. 文本营养 / 记录 LoRA（推荐先做） | B. 多模态菜品识别 LoRA |
|---|---|---|
| 解决什么 | `describe` 一句话记录、`estimate` 菜名+克数、`profile` 一份的量；严格 JSON、单位换算、增删改 | 照片 → `{"dishes":[...]}`：菜名、份量、营养、bbox |
| 需要数据 | 不需要图片；`seed_foods.json` 540 种食物自动生成约 2.8k 样本 | 需要带标注的中餐照片（CSV，见第 8 节） |
| 模型能力 | 冻结视觉层，只训语言层 | `finetune_vision_layers=True`，视觉+语言一起训 |
| 显存 | T4 实测峰值 11.24GB（float32 训练 + 梯度卸载）；T4 16GB 可跑 | 约 5GB 起；图片分辨率越高越吃显存 |
| 训练时间 | **T4 实测 69.9 分钟**（2.8k × 3 epoch，float32）；L4 / A100 支持 bf16 会更快 | 取决于图片数量，1k–2k 张约 2–4 小时（T4，估） |

**预期管理**：

- **能稳定提升**：裸 JSON 输出（无 markdown、无思考过程）、字段/单位/份量换算、`describe` 多轮增删改的完整清单、`meal_type` 与 `reply` 格式、对本地食物库 540 种食物的份量与营养记忆。
- **有限**：食物库之外的新菜只能给常识估算；2B 的营养数值精度有限，热量 MAPE 要以「基座 vs 微调」的对比为准，不要期待接近实验室数据。
- 轻卡的 `describe` 流程会先用本地食物库覆盖已匹配食物的营养（只保留模型解析出的名称/份量/单位），所以**文本 LoRA 主要解决「解析与格式」**；`photo` 流程完全使用模型给出的营养，**视觉 LoRA 才直接影响照片估算结果**。

---

## 1. 最短路径（TL;DR）

1. 打开 Colab：把 `tools/food_lora/train_qwen35_food_lora.ipynb` 上传到 Colab，或直接打开 GitHub 版本（推送后可用）：
   `https://colab.research.google.com/github/Yousaling0624/qingka/blob/main/tools/food_lora/train_qwen35_food_lora.ipynb`
2. Runtime → Change runtime type → **T4 GPU**（免费即可先跑通）或 Pro 的 L4 / A100。
3. 保持 `MODE = "text"`，从上到下 Run all。第一次安装 + 编译 kernel 约 5–10 分钟。
4. 看第 8 节的评测表（微调后 vs 基座），确认 `strict JSON`、`schema` 和 `kcal MAPE` 的改善。
5. 结果在 Google Drive 的 `MyDrive/qingka-food-lora/qwen35_2b_food_text_r16_e3/`：`lora_adapter/`、`eval_report.json`、`checkpoints/`。需要合并模型 / GGUF 时把 `EXPORT_MERGED` / `EXPORT_GGUF` 设为 `True`。

---

## 2. 租用 Google Colab 怎么选（2026-12 现状）

> 价格和配额会调整，以下为 2026-12 查到的信息；CU（compute unit）每小时消耗速率 Google 没有公开，别相信任何精确到小数点的「CU/小时」表。

| 方案 | 月费 | 每月 CU | 适合 |
|---|---:|---:|---|
| 免费 | $0 | 无 / 受限 | 先跑通 20–50 步 smoke test；随时可能排队或被回收，不能后台长跑 |
| Colab Pro | $9.99 | 100 | **推荐**：L4 / A100 优先，后台执行，12 小时级别会话；跑 2B LoRA 足够 |
| Colab Pro+ | $49.99 | 500 | 需要连续 24 小时执行、或一次跑很多实验时 |
| Google AI Plus / Pro / Ultra | 随 AI 套餐 | 50 / 200 / 1,000 / 2,000 | 已经在用 Google AI 套餐时，CU 会叠加到同一余额 |

要点（来自 Google Colab FAQ 与官方套餐页）：

- GPU 池随时间变化：常见 **T4 16GB、L4、G4、A100、H100**；具体给哪张卡「视可用性而定」，付费用户优先级更高，但不保证。
- 免费版一般最长 12 小时；Pro+ 在 CU 足够时可连续执行最多 24 小时；空闲超时和 VM 最长寿命没有公开固定值。
- 免费版禁止绕过 Notebook UI 的非交互用法（SSH、远程桌面、分布式 worker 等）；付费方案解除这些限制。
- **Colab 运行时会随时被回收**：所有产物必须写到 Google Drive 或 Hugging Face Hub。本笔记本默认把 checkpoint、adapter、评测报告写到 Drive。用 CLI 跑时不挂 Drive 的话，务必在训练结束立刻 `colab download` 拉回本机（本轮就是这样做的）。

补充实测经验（2026-12-25）：

- **免费版 T4 其实跑完了一次完整的非交互训练**：用 `uv tool install google-colab-cli` 安装后登录，运行 `colab new -s qingka-t4 --gpu T4` → `colab exec -s qingka-t4 --timeout 0 -f tools/food_lora/train_remote.py`，全程约 82 分钟无中断。注意官方 FAQ 对免费版绕过 Notebook UI 的非交互使用有限制条款（本轮 `colab usage` 在余额 0 CU 的免费账号上显示 `Usage rate: 1.32/hr`，其口径以 Google 为准），稳妥起见长跑建议用笔记本界面或付费版。
- **Windows 上用 Colab CLI 的坑**：官方 README 写不支持 Windows（本机实测可跑），但终端是 GBK 编码时，遇到 Unsloth 的 🦥 emoji 会抛 `UnicodeEncodeError: 'gbk' codec can't encode` 让本地客户端断开（远端任务不受影响，只是本地收不到输出）。解决：设 `PYTHONIOENCODING=utf-8`（PowerShell：`$env:PYTHONIOENCODING='utf-8'`）；Git Bash 用户下载 `/content/...` 路径前还要加 `MSYS_NO_PATHCONV=1`，否则 `/content` 会被转成 `C:/Program Files/Git/content`。
- **`google-colab-cli` 的 `--timeout` 是「无输出超时」**：默认 30 秒静默就断开连接，长时间编译/训练时务必传 `--timeout 0`。

### 选哪张卡

| GPU | 显存 | 2B 16-bit LoRA | 说明 |
|---|---|---|---|
| T4 | 16GB | 可以 | 免费版常见；T4 不支持 bf16，实测 Unsloth 对 Qwen3.5 自动回退 **float32** 训练（峰值显存约 11.2GB）；`unsloth install-kernels` 会跳过 flash_attn（需 sm80+），装 causal_conv1d + mamba_ssm |
| L4 | 24GB | 很舒服 | Pro 常见；Ada 架构，比 T4 快 2–3 倍 |
| A100 | 40GB | 很快 | 支持 bf16；预计 20–30 分钟（估算值）；CU 消耗更高 |
| H100 / G4 | — | 可用 | 视可用性，2B 没必要刻意追 |

**实测**（2026-12-25，免费版 Colab T4，float32 训练，2,776 条 × 3 epoch = 1,041 步，有效 batch 8，torch 2.8.0 / transformers 5.2.0 / unsloth 2026.12.16）：训练耗时 **69.9 分钟**（约 15 步/分钟），峰值显存 **11.24GB**；微调后与基座各评 40 条（4 任务 × 10）耗时约 10 分钟，全程（含装包和下载模型）约 82 分钟。L4 / A100 支持 bf16，通常会更快（A100 预计 20–30 分钟级别，估算值）。

### 在中国大陆使用 Colab 的现实问题

- 需要 Google 账号、可访问 Colab 的网络环境，以及外币支付方式（Pro/Pro+）。
- 备选（同样能跑 2B LoRA）：
  - **Kaggle Notebooks**：每周约 30 小时 T4×2 或 P100 额度，免费；需要验证手机号；注意数据集许可证。
  - **魔搭 ModelScope Notebook**：阿里系，对 Qwen 模型下载友好，常有免费 GPU 时长（以当期活动为准）。
  - **AutoDL / RunPod / Vast.ai**：按小时租 4090 / A10 / A100，适合不想折腾 Colab 的情况；成本按平台实时价格为准。
- 无论用哪家，本目录的 `build_dataset.py` 和 `train_qwen35_food_lora.ipynb` 都能用，只需改路径和 GPU 检查。

---

## 3. 训练数据是怎么来的

`build_dataset.py` 读取两个仓库内文件，**不依赖任何外部营养数据**：

- `assets/seed_foods.json`：6907 种食物（每 100g 的热量/蛋白/脂肪/碳水/钠 + 常见份量单位，含 170+ 连锁餐饮/茶饮/便利店/包装品牌）。其中 107 种 0 热量食物（无糖茶饮、气泡水、水、盐等）被跳过，因为 App 的 `estimate`/`profile` 解析器要求 `calories > 0`。全量生成样本量较大，调试时可先用子集验证流程。
- `lib/core/services/ai_service.dart`：直接抽取 `_systemPrompt` / `_estimatePrompt` / `_profilePrompt` / `_describePrompt` 四个系统提示词（单行 `static const _xxxPrompt = '''...''';` 格式），保证训练与 App 推理**逐字一致**。如果以后改了 Dart 提示词，重新生成数据集即可同步；提取失败会直接报错，不会悄悄用旧提示词。

生成 4 类任务（全部是 App 现有的 JSON 契约）：

| 任务 | system prompt | user 示例 | assistant 输出 |
|---|---|---|---|
| `profile` | `_profilePrompt` | `菜名：全麦面包` | `{"name":"全麦面包","category":"主食","grams":25,"portion_label":"1片","units":[{"label":"片","grams":25}],"calories":62,...}` |
| `estimate` | `_estimatePrompt` | `菜名：米饭\n份量：300g` | `{"name":"米饭","category":"主食","grams":300,"calories":348,...}`（**这一份的总量**，不是每 100g） |
| `describe` | `_describePrompt` | `当前待记录清单：[]\n最新一句话：中午吃了两碗米饭和一份番茄炒蛋` | `{"items":[...],"meal_type":"lunch","reply":"已记下 2 碗米饭、1 份番茄炒蛋。"}` |
| `followup` | `_describePrompt` | `当前待记录清单：[{"name":"米饭","quantity":2,"unit":"碗","grams":300}]\n最新一句话：把米饭改成半碗` | 更新后的完整 `items`（未改动项也完整保留）+ `reply` |

实现细节（都已写进 `validate_sample`，构建时会逐条自检）：

- **每 100g → 每份换算**：`seed_foods.json` 是每 100g，所有答案都按「这一份的克数」换算；`profile` 的 `grams` 取第一个家用单位（如全麦面包 1 片 25g，而不是 2 片 50g），`portion_label` 与 `units[0]` 严格一致。
- **单位与数量**：`describe` 的消息用「1 碗 / 两碗 / 半碗 / 100克」等口语说法，答案里的 `quantity`/`unit` 保留用户说法；`grams = quantity × unit.grams`。
- **多轮**：`followup` 覆盖改份量、删除、追加、同时改+加、以及「今天天气怎么样？/谢谢」这类非食物消息（清单原样返回 + `reply` 说明）。
- **菜名保留**：`describe` 要求答案里的菜名逐字出现在用户句子里（对应 App 的「不要替换成相近菜名」规则）。
- **类别**：只使用 App 的 12 个分类枚举。
- **切分**：按食物分层留出 5%（26 种）作为 `val_unseen_foods.jsonl`，**完全不进训练集**；其余按任务分层随机 90/10 切 `train.jsonl` / `val.jsonl`。

默认产出（`--seed 20261225`，可复现）：

```text
train: 2776 条（514 种食物）{describe: 925, estimate: 925, followup: 463, profile: 463}
val: 308 条（246 种食物）{describe: 103, estimate: 103, followup: 51, profile: 51}
val_unseen_foods: 156 条（26 种食物）
```

### 已知局限

- 训练只覆盖 `seed_foods.json` 里的**精确菜名**。带括号的名字（如 `包子（猪肉）`、`鸡蛋（煮）`）在用户口语里很少这样说；`build_dataset.py` 目前不做别名/简称映射。要提升真实场景，优先补「口语说法 → 同一道菜」的样本（见第 9 节）。
- 数据里没有营养估算的不确定性（`confidence` 固定 0.9），也没有「库外新菜」的合成样本；模型对未见过的菜只能靠基座常识。
- 4 种 0 热量食物被排除；`describe` 对它们的处理（如无糖可乐）不在训练范围内。
- 种子数据里蔬菜的「4×蛋白 + 9×脂肪 + 4×碳水」与热量有偏差（膳食纤维、酒精等），这是正常的，**不要**按宏量反推热量；一切以 `seed_foods.json` 的 `calories` 为准。

---

## 4. 在 Colab 上跑

笔记本 `train_qwen35_food_lora.ipynb` 共 10 节，按顺序执行即可：

1. **配置**：`MODE="text"`、`MODEL_NAME="unsloth/Qwen3.5-2B"`、`EPOCHS=3`、`PER_DEVICE_BATCH=2`、`GRAD_ACCUM=4`、`LORA_R=16`、`USE_DRIVE=True` 等。
2. **环境检查**：`nvidia-smi` 与磁盘；此时不 `import torch`，避免缓存 Colab 自带的旧 torch。
3. **安装**：Unsloth 官方 Qwen3.5-2B notebook 的固定版本：`torch==2.8.0`、`transformers==5.2.0`、`trl==0.22.2`、`tokenizers 0.22–0.23`、`unsloth install-kernels`、`torchao>=0.16.0`。
4. **Drive + 仓库**：挂载 Drive，`git clone` 仓库（公开仓库；私有/失败时把仓库放到 Drive 并改 `REPO_DIR`）。
5. **生成数据集**：调用 `build_dataset.py`，打印 split 统计与第一条样本。
6. **加载模型 + LoRA**：`FastVisionModel.from_pretrained(..., load_in_4bit=False, use_gradient_checkpointing="unsloth")`；`get_peft_model(...)`。
7. **训练**：`UnslothVisionDataCollator` + `SFTTrainer` / `SFTConfig`；`train_on_responses_only=True`；checkpoint 每 100 步写到 Drive。
8. **评测**：微调后 vs 基座（`model.disable_adapter()`），输出 markdown 表和 `eval_report.json`。
9. **试一条真实句子**：用 App 原始的 `describe` 系统提示词推理。
10. **保存/导出**：LoRA adapter（默认）、合并 16-bit、GGUF q4_k_m、推 HF Hub（可选）。

### 关键参数为什么这么选

| 参数 | 值 | 原因 |
|---|---|---|
| 加载器 | `FastVisionModel` | Qwen3.5-2B 是统一 VLM，官方 2B notebook 用 `FastVisionModel`；文本模式也走同一条路径并冻结视觉层（collator 支持纯文本行） |
| 量化 | `load_in_4bit=False`（16-bit LoRA） | Unsloth 文档明确不建议对 Qwen3.5 用 4-bit QLoRA（量化误差偏大）；2B 的 16-bit LoRA 约 5GB 显存，T4 足够 |
| `r` / `alpha` | 16 / 16 | 官方 notebook 默认；2B 窄领域任务足够，过拟合时先降 epoch 再考虑降 r |
| `learning_rate` | 2e-4 | 官方 notebook 默认；配合 linear scheduler + 3% warmup |
| `epochs` | 3 | 2.8k 样本 × 3 约 8.3k 次更新；1 epoch 欠拟合，5+ 容易背答案（用 `val_unseen_foods` 观察） |
| `MAX_SEQ_LENGTH` | 2048 | 系统提示词 600–800 tokens + 回答 150–350 tokens；OOM 降到 1536 |
| 有效 batch | 2 × 4 = 8 | T4 16GB 稳妥；L4/A100 可加大到 4 × 4 或 8 × 2 |
| loss | `train_on_responses_only=True` | 只训 assistant 回答，长系统提示词不参与 loss；`instruction_part="<|im_start|>user\n"`，`response_part="<|im_start|>assistant\n"` |
| 思考模式 | 默认非思考 | Qwen3.5-2B 默认非思考；chat template 在 assistant 轮渲染 `<think>\n\n</think>\n\n{answer}`，与 App 推理一致。不要用 `/think`、`/nothink`（Qwen3.5 不支持软切换） |
| checkpoint | 每 100 步，保留 2 个 | 写 Drive；Colab 断开后 `RESUME=True` 重跑即可续训 |

### 中途断开怎么续训

1. 重新打开 Colab，从第 1 节跑到第 6 节（配置、安装、数据、加载模型）。
2. 把 `RESUME = True`，执行第 7 节；`trainer.train(resume_from_checkpoint=...)` 会找 `RUN_DIR/checkpoints/checkpoint-*` 中步数最大的一个。
3. 如果改了 `EPOCHS` / 数据 / `MODEL_NAME`，不要续训，换一个新的 `RUN_NAME` 从头跑。

---

## 5. 评测与验收

`eval_utils.py` 的 JSON 提取与 App 的 `AiService.decodeJsonObject` 一致（去 markdown 围栏、取第一个 `{` 到最后一个 `}`），同时单独统计**严格 JSON**（裸对象、无多余文字）。指标：

| 指标 | 含义 |
|---|---|
| `strict JSON` | 输出就是裸 JSON 对象的比例（App 提示词要求「不要 markdown、不要思考过程」） |
| `JSON` | 按 App 规则能解析出对象的比例 |
| `schema` | 字段、枚举、范围、`units[0] == grams`、`reply` 非空等是否满足 App 解析器 |
| `kcal MAPE` | 热量平均绝对百分比误差（越低越好；相对基座看改善） |
| `kcal ≤20%` | 热量误差在 ±20% 以内的比例 |
| `grams MAE` | 克数平均绝对误差（describe/followup 是每个匹配菜品的平均） |
| `name` / `unit` / `items exact` / `meal_type` | 菜名保留、单位一致、清单菜名多重集合完全一致、`meal_type` 一致 |

怎么读结果：

- **先看格式**：`strict JSON`、`JSON`、`schema` 应接近 100%；微调后如果仍低于 95%，优先查评测样本输出（`eval_predictions.jsonl`）是不是被截断（`max_new_tokens=384` 对 3 道菜可能不够，可调大）或数据/模板有问题。
- **再看行为**：`items exact`、`meal_type`、`name`、`unit` 应明显高于基座；这是 LoRA 最可靠的收益。
- **最后看营养**：`kcal MAPE` 在 `profile`/`estimate` 上应明显低于基座（库内食物是记忆题）；`val_unseen_foods.jsonl` 上的数值误差不会太好，属于正常泛化水平。
- **别只看 loss**：loss 低不等于 JSON 合法；以 `eval_report.json` 为准。

### 首轮真实训练结果（2026-12-25，T4 免费版，text 模式，r=16, 3 epoch）

验证集每任务抽 10 条、共 40 条（同一批样本，贪心解码 `max_new_tokens=384`）：

| 指标（全体 40 条） | 基座 Qwen3.5-2B | 微调后 |
|---|---:|---:|
| 严格 JSON | 50% | **100%** |
| JSON 可解析 / schema 合规 | 50% / 50% | **100% / 100%** |
| 热量 MAPE（profile/estimate） | 76.1% | **20.8%** |
| 热量误差 ≤20%（profile/estimate） | 40% | **80%** |
| 菜名保留 | 100% | **100%** |
| 单位一致（unit） | 10% | 60%（describe/followup 为 100%，profile 为 60%） |
| 清单菜品完全一致 / meal_type 一致 | —（基座 describe 解析全失败） | **100% / 100%** |

分任务（微调后）：`estimate` 热量 MAPE **8.5%**（90% 在 ±20% 内）、`describe` 清单菜品 100% 对、菜品热量 MAPE 11.3%、`followup` 增删改后清单 100% 对；`profile` 是弱项——MAPE 33.2%，`units` 对齐 60%，主要是「几克的单位到底叫份还是个/段」（如 寿司 预测 100g/1份 vs 种子库 25g/1个）记住了常见规格但没完全背下库里的 544 个单位。基座在 `describe`/`followup` 上 strict JSON 为 0%，因为会把 `"quantity": "半碗"`（字符串而非数值）和 `"]]"]` 这类括号写错——App 提示词明确禁止，基座不听。

未见过食物泛化（`val_unseen_foods` 每任务抽 10 条、共 40 条，这 26 种菜名训练期完全没见过；`kcal MAPE` 受小热量基数影响极大，两者均值都被「无糖乌龙茶」这类 3 千卡/5 千卡样本放大，更应看 100% 的 JSON 与清单准确率）：

| 指标（unseen 40 条） | 基座 | 微调后 |
|---|---:|---:|
| 严格 JSON / schema 合规 | 60% / 52.5% | **100% / 100%** |
| `estimate` 热量误差 ≤20% | 30% | **70%** |
| `describe`/`followup` 清单菜品完全一致 | 50%（仅统计解析成功的 10 条中的 5 条） | **100%** |
| 清单内菜品热量误差 ≤20%（匹配项） | 0% | **51.7%** |
| `meal_type` 正确 | 75% | **100%** |

也就是说：**对没见过的菜名，模型学到的主要是「严格按 App 契约输出 + 不瞎改菜名 + 合理给家常份量」，热量数值只能当粗略常识估算**（56 个菜品级误差中位数约 19.6%，82% 在 ±50% 内）。在轻卡里，库内食物的精确热量本来就由本地库兜底；陌生菜靠模型估算正是这套 LoRA 最实用的落点。

若要进一步压低 `profile` 单位对齐误差：可在 `build_dataset.py` 中给 `profile` 增加「直接背住 units[0]」的显式训练（加大 profile 占比），或对库内 544 种食物继续靠 App 的 `DescribeLogService.matchLocal` 本地库覆盖（已命中的食物本来就不吃模型营养值）。

---

## 6. 导出与部署

训练完成后 `RUN_DIR`（Drive）里会有：

```text
lora_adapter/          # PEFT LoRA adapter + processor/tokenizer 配置
checkpoints/           # 最近 2 个训练 checkpoint
eval_report.json       # 微调前后指标
eval_predictions.jsonl # 每条评测样本的模型输出与标准答案
merged_16bit/          # 可选：EXPORT_MERGED=True
gguf/                  # 可选：EXPORT_GGUF=True（q4_k_m）
```

- **LoRA adapter**：加载方式
  ```python
  from unsloth import FastVisionModel
  model, tokenizer = FastVisionModel.from_pretrained("lora_adapter", load_in_4bit=False)
  ```
- **合并 16-bit**：`save_pretrained_merged(..., save_method="merged_16bit")`，约 4.6GB；可交给 transformers / vLLM。注意 Unsloth 文档提示 **vLLM 0.16.0 不支持 Qwen3.5**，需要等 0.17.0（文档写作 0.170）或 nightly。
- **GGUF**：`save_pretrained_gguf(..., quantization_method="q4_k_m")`，约 1.5GB，给 llama.cpp / Ollama 用（Ollama 已宣布支持 Qwen3.5 系列）。导出后若效果变差，先检查 chat template 与 EOS（`<|im_end|>`）是否和训练时一致。
- **接回轻卡 App**：App 的 AI 配置是 OpenAI 兼容接口（`Base URL` + `Bearer Key` + `/chat/completions`）。把合并后的模型用 vLLM（OpenAI 兼容 server）或 llama.cpp server 起在自有服务器/局域网，App 里「我的 → AI 功能」填该 Base URL 与模型名即可，不需要改 App 代码。注意：`describe`/`estimate` 会先在本地食物库覆盖已匹配项；`photo` 流程直接使用模型营养。
- **端侧**：2B 的 GGUF 有机会在高端 Android 上跑 llama.cpp，但需要额外的 JNI 集成、内存/发热评估，属于后续独立课题；当前先用服务端/局域网方案验证效果。

---

## 7. 视觉模式（菜品照片识别 LoRA）

Qwen3.5-2B 原生支持图像输入，官方 2B Vision notebook 就是 `finetune_vision_layers=True` 的视觉 LoRA。轻卡的照片提示词（`_systemPrompt`）要求输出：

```json
{"dishes":[{"name":"宫保鸡丁","category":"菜品","grams":250,"calories":500,"protein_g":37.5,"fat_g":30.0,"carbs_g":20.0,"sodium_mg":1750,"confidence":0.75,"bbox":[0.1,0.2,0.5,0.5],"portion_label":"1份","units":[{"label":"份","grams":250}],"assumptions":["按餐馆做法估算"]}],"note":"可选","image_quality":"good"}
```

### 数据格式

用 `vision_labels.example.csv` 作模板，每行一个菜品；同一 `image` 多行 = 一张照片多道菜。必填列：`image, dish_name, category, grams, calories, protein_g, fat_g, carbs_g, sodium_mg`；可选：`portion_label, units, bbox, confidence, assumptions, grams_min/max, calories_min/max, note, image_quality`。完整说明见笔记本最后一节和脚本顶部 docstring。

```bash
python tools/food_lora/build_vision_dataset.py \
  --labels /content/vision_labels.csv \
  --images-dir /content/vision_images \
  --out-dir /content/vision_food_lora_data
```

然后 Colab 里 `MODE = "vision"` 从第 5 节重跑（同一个笔记本；模型加载、训练、评测、导出全部复用）。

当标注来自 `auto_label.py` 时，可同时传入复核队列，把银标太不可靠的整张图排除出训练集（`manifest.json` 的 `excluded` 记录排除数量）：

```bash
python tools/food_lora/build_vision_dataset.py \
  --labels /content/vision_labels.auto.csv \
  --images-dir /content/vision_images \
  --review-queue /content/review_queue.csv \
  --exclude-flags name_no_majority,food_detection_disagrees,non_food,all_dishes_dropped,all_runs_failed,image_unreadable \
  --out-dir /content/vision_food_lora_data
```

`--exclude-flags` 接受 `;` 或 `,` 分隔的多个 flag，必须与 `--review-queue` 同时使用；数值类标记（`nutrition_from_teacher`、`seed_kcal_mismatch`、`numeric_disagreement` 等）不影响训练可用性，默认保留。`auto_label_colab.ipynb` 的 `EXCLUDE_FLAGS` 使用同一组默认值。

### 视觉 LoRA 的 CLI 训练与评测（T4 实测路径）

`train_remote_vision.py` 是无笔记本的视觉训练脚本：`FastVisionModel` + `finetune_vision_layers=True`（r=16、3 epoch、有效 batch 8、`MAX_SEQ_LENGTH=2048`、`optim="adamw_8bit"`；micro-batch 2 在 T4 上 OOM 时自动退回 1×8 从头重跑）。加 `--language-only-lora`（或环境变量 `QK_LANGUAGE_ONLY_LORA=1`）时改为 `finetune_vision_layers=False`、只训练语言层，运行名带 `_lang` 后缀，导出的 adapter 可直接用 `export_vision_text_lora.py` 转成外置 GGUF LoRA（仍走同一套视觉数据与评测），训练后保存 `lora_adapter/`，再从验证集固定种子随机抽 32 张（`EVAL_SAMPLES=32`；`val.jsonl` 按类别目录排序，直接取前 N 条只会覆盖约 8 个类别）分别评测微调后与基座（`disable_adapter()`）输出（`EVAL_MAX_NEW_TOKENS=896`；实测验证集答案最长 761 tokens），指标包括严格 JSON / JSON / schema 合法率、菜名命中率、菜品数一致率、分类一致率、热量 MAPE、≤20% 命中率、克数与营养 MAE，最终把报告、预测与 adapter 打进 `artifacts.zip`。评测读图时按 collator 默认规则把宽度缩到 ≤512，与训练预处理保持一致；模型加载不经过 HF `datasets`/Arrow（`MessagesDataset` 直接返回 Python dict，避免 `load_dataset("json")` 把 assistant 的 JSON 字符串 content 推断为 struct(dict) 后 `apply_chat_template` 报 `Unexpected content type`）。路径可用 `QK_REPO_DIR` / `QK_DATA_DIR` / `QK_RUN_DIR` 覆盖，默认 `/content/...`。

```bash
# 数据：本地 build_vision_dataset.py 产物（图片路径需是 VM 上的 /content/vision_images/...）
# 1) 新建并准备 T4 会话（只有 1 个活跃会话额度时需先释放旧会话）
colab new -s qingka-vision --gpu T4
# 2) 在 VM 内安装环境（与笔记本第 3 节相同的版本组合：torch 2.8.0 / transformers 5.2.0 / trl 0.22.2 / unsloth）
#    并把仓库里的 eval_utils.py 与 train_remote_vision.py 放到 /content/qingka/tools/food_lora/
# 3) 上传 vision_images.zip 与 vision_data.zip 并解压到 /content/vision_images、/content/vision_data
colab upload -s qingka-vision build/cfn_vision_full/vision_images.zip /content/vision_images.zip
colab upload -s qingka-vision build/cfn_vision_full/vision_data.zip /content/vision_data.zip
# 4) 启动训练（无输出超时限制）
colab exec -s qingka-vision --timeout 0 -f tools/food_lora/train_remote_vision.py
# 5) 完成后立刻下载产出（VM 回收前）
colab download -s qingka-vision /content/qingka_vision_run/artifacts.zip build/vision_lora_artifacts.zip
```

`train.jsonl` / `val.jsonl` 内嵌的图片是绝对路径字符串，Unsloth 的 `UnslothVisionDataCollator` 会经 `process_vision_info` 从路径按需读图（不需要额外 `images` 列）。脚本开头会做预检：确认所有图片存在、collator 能读出图片占位并保留 assistant JSON 的监督 token，并抽最长答案样本测量真实序列长度以发现截断风险（本数据集 1991 张图经 collator 默认 `resize="min"` 把宽缩到 ≤512 后，最长 1634 tokens、中位 990，因此 2048 不会截断：collator 对 `qwen3_5` 取不到 `vision_config.image_size`，回退为 512）。`QK_RESUME=1 colab exec ...` 可从 `/content/qingka_vision_run/checkpoints/` 最近 checkpoint 续训。

#### 抗断连 Colab 驱动与公开 HF Checkpoint 同步（推荐长跑使用）

免费 T4 在客户端无心跳约 20 分钟后会被回收，`/content` 易失盘清空。`train_remote_vision.py` 内置了 `HFCheckpointCallback` 与 `QK_RESUME` 续训，配合本地驱动 `colab_train_driver.py` 使用：

- **公开仓库**：`QK_HF_CKPT_REPO`（默认 `yousa0624/qingka-food-db-aligned-lora`）在创建/上传前一律强制 `private=False`（公开开源）；若已有同名私有仓会被改为公开，否则拒绝上传。
- **每 50 步自动备份**：`save_steps` 默认 50（`QK_SAVE_STEPS` 可改），每次 `on_save` 把 `checkpoint-<step>/` 上传到 HF 仓根目录并清理远端只保留最新 2 个；上传失败只打印告警，不中断训练。
- **断点续训**：当 `QK_RESUME=1` 时，先从 HF 仓下载远端最新的 `checkpoint-<step>/`（或 `latest_checkpoint/`）到本地 `checkpoints/`，再与本地已有 checkpoint 比较取步数最大者传给 `trainer.train(resume_from_checkpoint=...)`。
- **最终双保险**：生成 `lora_adapter/` 与 `artifacts.zip` 后自动上传到 HF 仓 `final/` 目录，日志打印 `HF_FINAL_SYNCED` 后再输出 `ALL_DONE`。
- **本地驱动 `tools/food_lora/colab_train_driver.py`**：
  - 从 `~/.cache/huggingface/token`（或环境变量 `HF_TOKEN`）读取 token，通过临时编码的 stdin 脚本写入 VM `/tmp/.qk_hf_token`（权限 0600，训练进程启动读取后立即删除；**token 不出现在 argv、`--env`、日志或 stdout**）。
  - 复用或新建 `qingka-db-lora` T4 会话；自动装依赖、上传 `build/food_lora_db_aligned/` 数据（仅 jsonl/json 打包为 `.tar.gz`，小于等于 2 MB 走 `colab upload` 且带 4 次重试，超过 2 MB 自动切分片）与 `vision_images.zip`（2 MB 分块幂等上传、每片 4 次重试，已存在且大小一致的分片跳过，远端合并校验 SHA-256 后解压）、以非量化基座 `QK_LOAD_IN_4BIT=0` + `--language-only-lora` + `QK_EPOCHS=2` + `QK_RESUME=1` + `QK_SAVE_STEPS=50` 后台启动训练。
  - 每 120 秒一次心跳（`colab exec` 读取日志最新 `step`/`loss`、`nvidia-smi` 显存和训练进程存活状态），单行 flush 到 stdout 与 `build/food_lora_db_aligned/driver.log`。
  - 遇到 401/404 会话回收或连续 4 次心跳失败，自动释放旧会话、新建 T4、重新上传数据（分片秒传）、以 `QK_RESUME=1` 从 HF 最新 checkpoint 续训（最多重连 6 次）。
  - 检测到 `ALL_DONE` 且 `lora_adapter/adapter_model.safetensors` 就绪后，自动下载 `artifacts.zip`、`lora_adapter/adapter_model.safetensors`、`lora_adapter/adapter_config.json` 到 `build/food_lora_db_aligned/`（Colab 下载失败时自动从 HF 仓 `final/` 兜底拉取），完成后 exit 0。

启动命令（Windows PowerShell / Git Bash，或挂外层后台长任务）：

```bash
PYTHONIOENCODING=utf-8 python tools/food_lora/colab_train_driver.py
# 只检查 token 与公开 HF 仓库连通性（private=False）而不启动训练：
PYTHONIOENCODING=utf-8 python tools/food_lora/colab_train_driver.py --check-hf-only
```

**Kaggle Notebook 运行**：把 `wrapper_template.py` 生成的纯 Python notebook（内嵌脚本/标注，节点内用 HTTP Range 拉 ChineseFoodNet 图片）推到 Kaggle 更省事，不需要上传图片数据集或本机 Colab。Kaggle 账号未完成手机验证时，即使 metadata 写 `enable_gpu: true` / `enable_internet: true`，运行时也没有 GPU 且无外网；验证后 T4×2 + 外网正常。构建与推送方式见 `build/kaggle_vision/build_kernel.py`（本地 scratch 目录，不入库）。

### 首轮视觉 LoRA 真实结果（2026-12-25，Kaggle Notebook T4，r=16, 3 epoch）

- **数据**：ChineseFoodNet 208 类 × 10 张 = 2080 张 → `deepseek-v4.1-flash` 每图 3 次采样自动预标注（6240/6240 次调用成功，2185 个菜品草稿、864 个命中当日的 `assets/seed_foods.json`（当时 544 种）按克数回填营养、1 张判为非食物）→ `build_vision_dataset.py --review-queue ... --exclude-flags ...` 整图排除 88 张，最终 **1991 张图 / 2097 个菜品**（train 1792、val 199，val 覆盖 131 类）。标签是教师**银标**，不要当人工金标。
- **训练**：`train_remote_vision.py` 在 Kaggle Notebook 的 2×T4 节点上跑（Unsloth 实际用 1 张 T4），672 步（batch 2×4、3 epoch），**97.9 分钟**（约 8.8 秒/步，Unsloth 自动切 float32），`train_loss=0.6685`，峰值显存 **12.32 GB / 14.6 GB**，全程未 OOM；预检最长样本 1634 tokens（`MAX_SEQ_LENGTH=2048`，截断 0）。装环境、拉图与生成 VM 路径 jsonl 都在同一 kernel 开头的 wrapper 里完成。
- **评测**：从验证集固定种子随机抽 32 张（29 个类别），贪心解码（`max_new_tokens=896`），微调后与 `disable_adapter()` 基座各跑同一批：

| 指标（32 张） | 基座 | 微调后 |
|---|---:|---:|
| 严格 JSON | 93.8% | **100%** |
| JSON 可解析 / schema 合规 | 93.8% / 90.6% | **100% / 100%** |
| 菜品数一致 | 93.3% | 93.8% |
| 菜名集合完全一致（`dish_names_ok`） | 20.0%（6/32） | **56.3%（18/32）** |
| 逐菜名匹配率（`dish_name_match_rate`） | 20.0%（6/35） | **58.9%（20/35）** |
| 分类一致 | 100% | 100% |
| 热量 MAPE（仅匹配到菜名的菜品） | 32.2%（n=6） | **16.5%（n=20）** |
| 热量中位 APE | 36.7% | **12.1%** |
| 热量误差 ≤20% | 33.3% | **70.0%** |
| 克数 MAE | 106.7 g | **52.8 g** |
| 蛋白 / 脂肪 MAE | 19.4 / 8.2 g | **7.6 / 5.7 g** |
| 碳水 / 钠 MAE | 27.2 g / 998.5 mg | **7.8 g / 417.4 mg** |

读表注意：

- 热量/营养误差只统计「预测菜名与银标菜名**逐字相等**」的菜品，因此基座分母 n=6、微调 n=20，不是同一批菜；它反映的是「菜名答对之后估得准不准」。不依赖菜名匹配的「每张图全部预测菜品总热量 vs 银标总热量」：微调 23.1% APE / MAE 128 kcal（预测均值 505 vs 银标 562 kcal），基座 36.8% / 247 kcal（均值 370 kcal；其中 2 条非法 JSON 按 0 计）。基座在匹配菜品上有符号误差均值 −16.5%、中位 −23.6%，明显低估；微调 −2.6% / 0.0%。
- 基座有 2 张单菜图陷入复读循环（输出 2552 字符，反复输出 `units` 对象），导致 JSON / schema 失败；微调 32 条全部是约 456–520 字符的合法裸 JSON，`note`、`image_quality`（good 30 / fair 2）以及每个匹配菜品的 `bbox`、`portion_label`、`units`、`assumptions` 都齐全。
- 仍错的 14/32 张里，一部分是银标与常用名的口径差异（`炒毛豆` vs `毛豆（熟）`、`清炒花菜` vs `炒花菜`、`韭菜炒鸡蛋` vs `韭菜炒蛋`），也有真实误判（`豉油鸡` vs `可乐鸡翅`、`啤酒鸭` vs `红烧鸡爪`、`土豆焖排骨` vs `大盘鸡`、`香菇蒸鸡饭` vs `黄焖鸡米饭`）；2 张多菜图（薯条+番茄酱、一图三菜）微调只认出主菜——配菜/多菜是下一步补数据的重点。`confidence` 均值 0.952，但菜名集合准确率 56%，**不能**把模型自报置信度当准确率用。
- 产出：`artifacts.zip`（85.3 MiB）内含 `lora_adapter/`（`adapter_model.safetensors` 88.2 MiB，target 为视觉+语言层的 attention/MLP/linear 投影）、`eval_report.json`、`eval_predictions.jsonl`、`eval_predictions_base.jsonl`、`run_status.json`。仓库不提交二进制，只保存在 Kaggle kernel 输出与本机 `build/`（不入库）。

### 视觉 LoRA 量化导出（Q4_K_M 主模型 + F16 mmproj，2026-12-26，Kaggle Notebook）

视觉 LoRA 同时改了语言层（186 个模块）和视觉塔（96 个模块）。llama.cpp 的外置 GGUF LoRA 只能作用在语言层，基座现有的 `mmproj-F16.gguf` 也不含视觉塔改动，因此完整的视觉微调需要把 LoRA 合并回基座 HF 权重后重新导出整档 GGUF（与「中餐定制 2B」当年同一思路），单条 Kaggle Notebook 流程约 16 分钟（CPU 编译 llama.cpp 365 秒、合并/转换/量化约 3 分钟、冒烟约 6 分钟）：

1. **直接 safetensors 合并（CPU，不加载模型 / PEFT）**：`snapshot_download` 拉 `unsloth/Qwen3.5-2B`（固定 revision `fffbc0d8711cf87df6d1f97938c5e50ef94aadc7`，与文本 LoRA 同一基座，单 shard 4,548,221,488 B），对 `adapter_model.safetensors`（SHA-256 `bc5fc80e6413b1d756b931657d48460da92221e80930e8d4cc569c67a8ded2cf`，92,524,784 B）里 282 对 `lora_A`/`lora_B`（186 语言 + 96 视觉，r=16、alpha=16、scale=1；基座 tensor 名 = 去掉 `base_model.model.` 前缀 + `.weight`）逐模块算 `W' = W + (B @ A) * alpha / r`，fp32 计算后转回原 dtype，存成单个 `model.safetensors`（4,548,221,488 B，632 个 tensor 与基座一致）。合并前后相对 L2 变化：`model.language_model.layers.0.linear_attn.in_proj_a` 0.824%、`model.visual.blocks.0.attn.qkv` 1.319%。282 个模块合并 13 秒。
2. **llama.cpp 转换与量化**（固定 commit `0376b39f91ade6d482b3a863771cb18114c6fa9e`；`convert_hf_to_gguf.py` 已原生注册 `Qwen3_5ForConditionalGeneration` 的 qwen35 文本与 qwen3vl mmproj，无需打补丁）：
   ```bash
   python llama.cpp/convert_hf_to_gguf.py merged_16bit --outtype bf16 --outfile model-bf16.gguf         # 3,897,385,728 B（含 blk.24 nextn MTP 层）
   python llama.cpp/convert_hf_to_gguf.py merged_16bit --mmproj --outtype f16 --outfile mmproj-f16.gguf # 668,226,592 B
   llama.cpp/build/bin/llama-quantize model-bf16.gguf out/QingKa-Food-Vision-2B-Q4_K_M.gguf Q4_K_M       # 1,322,981,760 B（85 秒）
   ```
   未用 imatrix / Unsloth Dynamic（不是 `UD-Q4_K_XL`）：普通 `Q4_K_M`（16.0 BPW → 5.4 BPW）；mmproj 与 App 主力档一致用 `F16`。
3. **产物**（Kaggle 私有 kernel `yousaling0624/qingka-vision-quant` v4 的输出 `out/`，仓库不提交二进制；`kaggle kernels output yousaling0624/qingka-vision-quant` 可取回，约 1.9 GB）：

| 文件 | 字节数 | SHA-256 |
|---|---:|---|
| `QingKa-Food-Vision-2B-Q4_K_M.gguf` | 1,322,981,760 | `99f480ef36a36eeecc6a3ead514debb7c89d46caf35b1c714d5eaf4a3e936a91` |
| `QingKa-Food-Vision-2B-mmproj-F16.gguf` | 668,226,592 | `005b1ab556993e8dfaf4cf9e620176c026ca07562d4e73bd4c7c03c8e31182e9` |

   两次独立 kernel 运行（v2 与 v4）的字节数与 SHA-256 完全一致。量化产物已发布到公开仓库 `yousa0624/qingka-food-vision-2b-gguf`（固定 revision `7ca819ac7105469e9899acabb02df6ac8ed2da2e`，仓库含上述两个 GGUF 与中文模型卡，上传后 `list_repo_tree` 的 LFS SHA-256 与本地一致），并在 App 中登记为「视觉微调 2B」档位（`LocalModelTier.vision` / `LocalModelCatalog.vision`，`supportsVision = true`、`supportsCustomLora = false`，本地模型页「选择档位」里可一键下载并使用）。App 主力档 2B 仍是基座 `UD-Q4_K_XL` + `mmproj-F16`。本次量化导出的构建脚本放在本地 scratch `build/kaggle_vision/`（不入库），量化 kernel 通过 `kernel_sources` 挂载训练 kernel 输出里的 adapter。
4. **冒烟验证（CPU，`llama-mtmd-cli`，`-c 4096 -n 896 --temp 0 --seed 3407`）**：加载上面两个 GGUF 跑 6 张验证集图片，每张 49–68 秒、6/6 正常退出；与同一 6 张图的微调 FP32（HF 评测脚本）对比：

| 指标（6 张） | Q4_K_M + llama.cpp CPU | 微调 FP32（参考） |
|---|---:|---:|
| 严格 JSON / JSON / schema | 100% / 100% / 100% | 100% / 100% / 100% |
| 菜品数一致 | 66.7% | 66.7% |
| 菜名集合完全一致 | 50.0% | 66.7% |
| 逐菜名匹配率 | 58.3% | 80.6% |
| 热量 MAPE（仅匹配到菜名的菜品） | 14.7% | 5.9% |
| 热量误差 ≤20% | 75.0% | 83.3% |
| 克数 MAE | 82.5 g | 43.3 g |

   逐张：番茄炒蛋（330 vs 微调 312 kcal）、回锅肉（858 vs 910）、剁椒鱼头（320 g / 432 kcal vs 420 g / 520 kcal）、薯条（518 vs 540）菜名与数值都贴近微调结果；小笼包被识别成「馄饨」（基座同样答「馄饨」，微调 FP32 答「小笼包」）、蒜蓉粉丝蒸虾被识别成「蒜蓉油焖大虾」（基座「蒜蓉蒸虾」，微调「蒜蓉粉丝蒸虾」）。6 张里 4 张菜名与微调一致，说明语言与视觉 LoRA 都带进了 GGUF；其余差异可能来自 Q4_K_M 量化误差和 llama.cpp 的图像预处理（评测脚本把宽度缩到 ≤512，`llama-mtmd-cli` 用自身分辨率策略），样本只有 6 张，不能当作全量指标。
5. **踩坑：`llama-mtmd-cli` 不会传 `enable_thinking=false`**：该 commit 的单轮路径调用 `common_chat_format_single` 时不带 `chat_template_kwargs`，Qwen3.5 模板始终拿到 `enable_thinking=true`，模型先输出一长段思考再给 JSON（严格 JSON 0/6，第 6 张 896 token 耗尽被截断）；`-rea off` / `--chat-template-kwargs` 对它也不生效。冒烟时改用模型自带 `chat_template.jinja` 的副本（把 `enable_thinking is defined and enable_thinking is true` 条件强制为 `false`）通过 `--jinja --chat-template <文件内容>` 传入，输出即回到与微调一致的纯 JSON；GGUF 内嵌的仍是原版模板。App 本地运行时本来就用 `enableThinking: false`，不需要改 App。

### LoRA 适配器发布到 Hugging Face（2026-12-26）

两个 PEFT LoRA 适配器都已公开托管（命名空间与 `qingka-food-qwen35-2b-gguf` / `-litertlm` 相同），仓库根目录为标准 PEFT 布局（`adapter_config.json`、`adapter_model.safetensors`、tokenizer / processor 配置），并附中文模型卡（输出契约、训练超参、评测对比、加载与合并说明、局限）：

| 仓库 | 适配器 | 字节数 | SHA-256 | 固定 revision |
|---|---|---:|---|---|
| `yousa0624/qingka-food-vision-2b-lora` | 视觉 + 语言层（282 个模块），另含 `eval_report.json` | 92,524,784 | `bc5fc80e6413b1d756b931657d48460da92221e80930e8d4cc569c67a8ded2cf` | `405716c5b7a8c3a673003d1693532b569697f9cd` |
| `yousa0624/qingka-food-qwen35-2b-lora` | 仅语言层（纯文字） | 67,332,688 | `34b165e0e0eb9399cb97e9116cc3317c8dd616db114924c8cfbc0af362534aa2` | `aa1e570e4f33da3af0670257700c664f466fc163` |

- 纯文字适配器此前只放在 `qingka-food-qwen35-2b-gguf` 的 `lora-adapter/` 目录，现独立发布为 `qingka-food-qwen35-2b-lora`：从该公开仓库取回同一份文件后上传，权重字节数与 SHA-256 不变。
- 视觉适配器来自 Kaggle kernel 输出的 `artifacts.zip`，权重 SHA-256 与量化合并时使用的 `bc5fc80e…` 一致。
- 两个仓库上传后都用 HF `list_repo_tree` 的 LFS `oid` 与本地 SHA-256 核对一致，并确认公开可读（`private: false`，`library_name: peft`，`base_model` / `license` 卡片元数据已被识别）。
- 视觉 LoRA 的 GGUF 量化产物（`Q4_K_M` + `mmproj-F16`）已发布为 `yousa0624/qingka-food-vision-2b-gguf`（初始 revision `7ca819ac7105469e9899acabb02df6ac8ed2da2e`；路线 3 全模态 282 模块微调版已更新至固定 revision `1f399f704d8cfc70de1d319bb4b7f205d7995fe9`，见第 9 节），App 以「视觉微调 2B」档位一键下载；App 内「自定义 GGUF LoRA」入口仍只支持纯文本 LoRA，另提供从视觉 LoRA 提取语言层的外置 GGUF LoRA 预设（见下节）。
- 纯文字 LoRA 的 GGUF 适配器发布为 `yousa0624/qingka-food-qwen35-2b-lora-gguf`（固定 revision `5fb3a40fb4d9061d0a3cd2c3e37804dd1e8da61a`，`QingKa-Food-Text-LoRA-F16.gguf`，33,664,640 字节，SHA-256 `d02dfaeed4f782adabd089a409d5956a269b5645599633bced25f168fa21f6a8`），App 在「LoRA 微调」区一键下载并启用；也可用 `qingka-food-qwen35-2b-lora` 按上文命令自行转成 GGUF LoRA 后导入。
- 发布脚本与模型卡渲染脚本只放在本地 scratch `build/hf_lora_publish/`（不入库）；上传 token 只通过环境变量传入，不写入仓库或任何文件。

### 从视觉 LoRA 提取外置 GGUF LoRA（2026-12-28）

为了让已经下载原版「2B 主力档」（`UD-Q4_K_XL` + `mmproj-F16`）的用户不用再下 1.9 GB 的「视觉微调 2B」，`export_vision_text_lora.py` 从视觉 LoRA 的 PEFT `adapter_model.safetensors`（92,524,784 B）中只保留 186 个语言层模块（372 个 `lora_A`/`lora_B` tensor），跳过 96 个视觉塔模块（192 个 tensor），再用 llama.cpp 的 `convert_lora_to_gguf.py` 转成约 33 MB 的外置 GGUF LoRA。过滤只复制原始 tensor 字节，不解码/重编码，数值逐位不变。

```bash
python tools/food_lora/export_vision_text_lora.py \
  --adapter-dir build/hf_lora_publish/vision \
  --base-config build/hf_lora_publish/base_cfg/config.json \
  --llama-cpp-dir build/llama_cpp_src \
  --converter-python build/lora_convert_venv/Scripts/python.exe \
  --output build/vision_text_lora/QingKa-Food-Vision-Text-LoRA-F16.gguf \
  --manifest build/vision_text_lora/manifest.json
```

- 工作目录固定为 `<work_root>/QingKa-Food-Vision-Text-LoRA`，llama.cpp 会把目录名写入 `general.name`；重复运行产物字节数与 SHA-256 完全一致。
- 本次产物：`QingKa-Food-Vision-Text-LoRA-F16.gguf`，**33,664,224 字节**，SHA-256 `8281ca25075ecacb2e944b4ade38f041c666215e20c8496af3239012dd2b86cb`，372 个 GGUF tensor、8 个 KV，`general.architecture=qwen35`、`adapter.lora.alpha=16.0`。
- 产物已上传到 `yousa0624/qingka-food-qwen35-2b-lora-gguf`（与文本 LoRA 同一仓库），固定 revision `ca9d7f887c9007261624473cc5a3523b730c81d4`；App 的 `LocalModelCatalog.visionTextLora` 已改为固定 revision 的 HF / hf-mirror 地址，并继续校验大小与 SHA-256。此前临时托管的 GitHub 公开预发布 `https://github.com/Yousaling0624/qingka/releases/tag/lora-vision-2b-v1` 仍保留作备份。
- App 侧在「本地模型 → 模型微调（可选）」中显示为「轻卡中餐视觉增强 LoRA」预设，与「轻卡中餐文本 LoRA」并列；只叠加到「2B 主力档」，不会应用到「视觉微调 2B」（已合并视觉 LoRA）或 LiteRT-LM 档位。

### 食物库对齐视觉+文本 LoRA（DB-Aligned，2026-12-29）

- 训练：基于本地食物库菜名对齐后的视觉+文本混合数据（train 3,060 条：视觉 1,913 / 文本 1,147；val 294 条：视觉 166 / 文本 128），`lora_r=16`、`lora_alpha=16`、`lr=2e-4`、2 epoch、766 steps，`language_only_lora=True`（`finetune_vision_layers=False`）。
- 权重：`lora_adapter/adapter_model.safetensors` 共 372 个 tensor（186 个语言层模块 × A/B），视觉层 tensor 为 0。使用 `export_vision_text_lora.py` 导出 F16 GGUF LoRA：`QingKa-Food-DB-Aligned-LoRA-F16.gguf`，372 个 GGUF tensor（全部 F16）、8 个 KV（`general.architecture=qwen35`、`adapter.lora.alpha=16.0`），**33,664,224 字节**，SHA-256 `5a60fc0097c7a9a251a9ce0cc76ad9114ecf1a0d9ce4118b36f4bace04281aa2`。
- 发布：公开托管于 `yousa0624/qingka-food-qwen35-2b-lora-gguf`（`private=False`），固定 revision `65b81bd35458c804f005cc7406404ee43439fd35`（同仓附 `eval_report_db_aligned.json`）；备份仓 `yousa0624/qingka-food-db-aligned-lora` 亦公开存有该 GGUF 与 `eval_report.json`。HF 与 hf-mirror 公开直链匿名 `HEAD` 均为 200 且 `Content-Length=33664224`。
- App 接入：`LocalModelCatalog.dbAlignedLora`（`id = qingka-db-aligned-lora-2b`）作为独立新预设置于 `loraPresets` 首位（推荐），保留旧 `visionTextLora`（`qingka-vision-text-2b`）与 `textLora`（`qingka-text-2b`）不变，老用户已下载的 LoRA 本地缓存与 `presetId` 不受影响；新下载同样只写入单一外置 LoRA 槽并叠加到「2B 主力档」。


### 端侧 NPU 与视觉档位（2026-12-28）

- **一键适配 NPU**：App 通过 `PlatformBridge` 读取手机 SoC（`Build.SOC_MANUFACTURER` / `SOC_MODEL` / `ro.board.platform` 等），在「本地模型 → 高级设置 → NPU 加速」显示芯片型号；高通骁龙、联发科天玑、Google Tensor 显示「一键适配 NPU」，点击后自动下载官方 LiteRT NPU 运行库（2.4.1，Google Maven `dl.google.com/dl/android/maven2` / 阿里云 Google 镜像，高通另加 Maven Central 的 `com.qualcomm.qti:qnn-runtime:2.52.0`，只解压当前 Hexagon 代际的 Stub/Skel），校验 SHA-256、大小与 AArch64 ELF 后写入应用私有 `local_models/npu/`，自动切换到「NPU 优先」。三星等没有公开 LiteRT NPU 运行库的机型只显示「当前手机自动使用 GPU 加速，无需额外配置」，不再要求用户手动找 `.so`。
- **当前 NPU 适用范围**：`llamadart` 0.37.0 的 LiteRT-LM 原生路径支持 NPU 委托，但当前只有「中餐定制 2B」的 `.litertlm` 包带 NPU 元数据；GGUF 档位（2B 主力档、视觉微调 2B、0.8B 极速档）在「NPU 优先」下静默使用 GPU / CPU 最佳路径，不报 NPU 回退错误。
- **视觉档位 NPU 结论**：上游 LiteRT-LM 支持视觉 bundle，但 NPU 需要针对具体 SoC 编译/量化的 `.litertlm` 视觉编码器包；当前「视觉微调 2B」是合并 GGUF（Q4_K_M + mmproj-F16），llama.cpp 的 Hexagon HTP 后端在 `llamadart` 中未启用也未验证视觉输入，因此视觉档位暂不宣称 NPU 加速，继续走 GPU / CPU。未来若导出带 NPU 元数据的视觉 `.litertlm`，`LocalModelRuntime` 的 `.litertlm` + NPU → GPU → CPU 回退链可直接复用。

### 照片从哪来

- **自己拍/有明确授权的照片**最稳：同一道菜 30–100 张，覆盖不同餐馆做法、角度、光照、外卖盒/堂食盘；至少 20–50 道常见菜起步（盖饭/便当/面食套餐按 App 提示词合并成一条）。
- **公开数据集**：ChineseFoodNet（208 类、约 18.5 万张）、Food2K、UEC-FOOD-256 等只有菜名、没有营养标签，而且多为**研究用途许可**；商用前必须逐个核对许可证，并自行按《中国食物成分表》或菜谱补每份营养。Food-101 基本是西餐，不适合中餐。
- **合成图片**：只能补充排版/光照/背景变化，不能替代真实照片——模型需要学习真实中餐的外观和份量线索。
- **用户照片**：必须取得明确同意并做去标识化；默认不要用于训练。

### 建议规模

- 起步：20–50 道菜 × 30–100 张 ≈ 1,000–3,000 张；先看基座模型零样本表现（`RUN_BASE_EVAL=True`），再决定是否训视觉 LoRA。
- 标注重点：菜名（用户会怎么叫）、这一份的克数、热量/三大营养素/钠；`bbox` 只在菜品明显分开时标；`confidence` 用 0.6–0.8 表达估算不确定性。
- 切分：按图片随机 90/10；如果要看「新菜泛化」，另留几道完全没进训练的菜做 `val_unseen`（需要改脚本或手工拆分）。

### 自动预标注：用强 VLM 生成草稿（可选）

`auto_label.py` 把 OpenAI 兼容接口的强 VLM 当「教师」，批量生成**银标**草稿，再由你复核。它不把教师输出当金标：菜名先做别名归一与多数票，克数/热量取多次采样的中位数并保留区间，bbox 按 IoU 聚类，**命中 `assets/seed_foods.json` 的菜直接按每 100g × 克数回填营养**；每行都用 `build_vision_dataset.build_dish()` 校验。

```text
图片目录 → 每张图调用教师 --samples 次（默认 3）
        → 名称投票 / 数值中位数 + P25–P75 与教师区间 / bbox 聚类
        → 本地食物库回填营养
        → build_dish 校验 → vision_labels.auto.csv + review_queue.csv
```

输出在 `--out-dir`：

| 文件 | 内容 |
|---|---|
| `vision_labels.auto.csv` | 与模板同列，外加 `grams_min/max`、`calories_min/max`；可直接传给 `build_vision_dataset.py` |
| `review_queue.csv` | 所有带标记的图片：`flags`、`details`、成功/总调用次数、菜名 |
| `raw/<hash>_<run>.json` | 每次教师调用的原文与解析结果（审计用；`--resume` 复用成功调用） |
| `auto_label_report.json` | 统计：图片/菜品数、本地库回填数、flag 直方图、调用成功/失败数 |

先小批试跑，看复核队列与 `raw/` 抽样，再全量：

```bash
# 国内：阿里云百炼 Qwen4-Max（密钥只从环境变量读，不写入文件）
export FOOD_LABEL_API_KEY="sk-..."
python tools/food_lora/auto_label.py \
  --images-dir data/vision_images \
  --out-dir build/food_lora_auto \
  --base-url https://dashscope.aliyuncs.com/compatible-mode/v1 \
  --model qwen4-max --samples 3 --limit 20 --resume
```

```bash
# 本机 vLLM（无需密钥）
python tools/food_lora/auto_label.py \
  --images-dir data/vision_images \
  --out-dir build/food_lora_auto \
  --base-url http://127.0.0.1:8000/v1 \
  --model qwen --samples 1 --limit 20
```

Windows PowerShell 用 `$env:FOOD_LABEL_API_KEY = "sk-..."` 设置环境变量。模型名、Base URL 与价格以服务商官网为准；`--extra-body '{"enable_thinking": false}'` 可传供应商自定义参数（PowerShell 5.1 传单引号 JSON 会丢掉内层双引号，请改用 `--reasoning-effort none` 这类专用参数，或升级 PowerShell 7），`--reasoning-effort none|low|medium|high` 直接写入请求体 `reasoning_effort`，`--response-format none` 可关掉 `response_format=json_object`。全量时保持 `--resume`：中断后重跑只补尚未完成或失败的调用（`raw/` 里成功且模型、Base URL、提示词哈希都一致的记录直接复用；提示词哈希涵盖系统提示词、`--image-hints` 等，旧版本未写 `prompt_sha` 的缓存会重新调用一次）。

OpenCode Go 网关示例（DeepSeek V4.1 Flash 1214）：

- OpenCode Go 要求请求带自定义 `User-Agent`（脚本默认 `qingka-food-labeler/1.0`）和稳定的 `x-opencode-session` 头（用 `--session-id` 或环境变量 `FOOD_LABEL_SESSION_ID` 传入），否则会返回 `400 MissingSessionID`；模型列表里的 `chat-completions.base_url` 是 `https://opencode.ai/inference/go/openai/v1`，模型 ID 为 `deepseek-v4.1-flash`。
- 该模型默认开启思考链（`reasoning_content` 计入 `max_tokens`），建议显式传 `--reasoning-effort none`（等价于 `--extra-body '{"reasoning_effort":"none"}'` 或 `thinking: {"type":"disabled"}`，且 PowerShell 无需转义引号）关掉思考，并把 `--max-tokens` 提到 `3000`–`4000`，否则多道菜时容易在输出 JSON 中途被截断；想保留思考可改为 `"reasoning_effort":"low"` 并同步调大 `--max-tokens`。

```powershell
$env:FOOD_LABEL_API_KEY = "你的 OpenCode Go token"
python tools/food_lora/auto_label.py `
  --images-dir data/vision_images `
  --out-dir build/food_lora_auto `
  --base-url https://opencode.ai/inference/go/openai/v1 `
  --model deepseek-v4.1-flash `
  --session-id food-label-batch-1 `
  --reasoning-effort none `
  --max-tokens 4000 --samples 3 --limit 20 --resume
```

复核队列的 `flags`（`;` 分隔）：

| flag | 含义 |
|---|---|
| `image_unreadable` / `all_runs_failed` / `runs_failed` | 图片读不到 / 全部调用失败 / 部分失败（其余仍聚合） |
| `non_food` / `food_detection_disagrees` | 所有成功调用返回 `dishes: []` / 有的识别到、有的返回空 |
| `dish_count_varies` / `name_no_majority` / `low_vote_dishes` | 各次菜品数不一致 / 菜名无多数票（暂用最高票）/ 有低票菜名被丢弃 |
| `low_confidence` / `numeric_disagreement` | 置信度低于 `--min-confidence` / 克数或热量 IQR/中位超过 35% / 30% |
| `seed_kcal_mismatch` | 教师热量中位数与本地库按克数换算相差 > 30% |
| `nutrition_from_teacher` / `incomplete_nutrition` / `atwater_mismatch` | 菜名不在本地库（营养取教师中位数）/ 有字段缺失按 0 填 / kcal 与 4P+9F+4C 偏差 > 15% |
| `round_numbers` | 各次克数与热量几乎都是 50 的倍数，疑似凑整 |
| `bbox_unreliable` | bbox 无法解析或各次不一致，已省略 |
| `category_fallback` / `dish_dropped` / `all_dishes_dropped` | category 非法回退为「菜品」/ 某道菜未通过校验被丢弃 / 整张图没有可用行 |

常用参数：`--aliases alias.json` 追加别名（`{"西红柿炒蛋": "番茄炒蛋"}`，内置少量常见别名）；`--no-name-hints` 不把 544 个规范菜名放进提示词（省 token，但命中规范名会变少）；`--no-nutrition-backfill` 不回填本地库营养；`--bbox-format xywh|xyxy` 强制教师坐标格式（默认 `auto` 会识别 0–1000 的 `xyxy`）；`--image-hints hints.json` 给每张图一条来源类名软提示（配合 `fetch_chinesefoodnet.py` 用）；`--user-agent` / `--session-id` / `--extra-headers` 自定义请求头（OpenCode Go 网关需要）；`--reasoning-effort none`（写入请求体 `reasoning_effort`）；`--temperature`、`--concurrency`、`--min-confidence`、`--max-tokens`、`--timeout`、`--retries`。`--resume` 只复用模型、Base URL 和提示词哈希（含 image hints）都一致的 `raw/` 缓存。

### 从 ChineseFoodNet 抽子集（免 Kaggle 账号）与 Colab 运行

ChineseFoodNet（208 类、185,628 张、Kaggle `yihfeng/chinesefoodnet`、压缩包 19.4 GB）的下载链接支持 HTTP Range；`fetch_chinesefoodnet.py` 只读 zip 末尾约 28 MB 的 ZIP64 中央目录拿到所有图片的字节偏移（缓存到 `index_cache.json`），再按类别合并连续区间精准抽取，不需要 Kaggle 账号 / `kaggle.json`，也不用下整包：

```bash
# 只抽能命中本地 seed_foods.json 的 59 个类别（营养可自动回填），每类 10 张
python tools/food_lora/fetch_chinesefoodnet.py \
  --out-dir build/cfn_subset --only-seed-matched --per-class 10

# 指定类别：000 麻婆豆腐、005 酸辣土豆丝、071 宫保鸡丁、077 红烧肉
python tools/food_lora/fetch_chinesefoodnet.py \
  --out-dir build/cfn_subset --classes 0,5,71,77 --per-class 20
```

输出 `images/<类号>/<原文件名>.jpg`、`image_hints.json`（相对路径 → 中文类名，传给 `--image-hints` 作软提示：明确告诉教师原标签可能有错标、以画面为准，既提高菜名一致性也能顺手洗掉原数据集标签噪声）和 `fetch_report.json`。重跑同一个 `--out-dir` 时，**本次选中的类别目录会按当前抽样计划同步**：已存在的计划内图片跳过，不在计划内的旧图（比如把 `--per-class` 从 4 调到 10 后残留的旧样本）会被删除并记在 `images_removed`，避免旧图无提示混入标注；未选中的类别目录保留不动，但同样会写进 `image_hints.json`。208 类的编号对照见 `chinesefoodnet_classes.json`。注意该数据集主要用于学术研究，正式训练/发布前请自行确认许可。

**推荐在 Colab 上跑完整链路**（机房带宽拉图与调用教师都快，不需要 GPU）：

1. 在 Colab Secrets 配置 `OPENCODE_API_KEY` = OpenCode Go token（不必写进代码）。
2. 打开 `tools/food_lora/auto_label_colab.ipynb` 点 **Run all**：拉仓库 → `fetch_chinesefoodnet.py` 抽子集 → `auto_label.py`（`deepseek-v4.1-flash`，`--extra-body '{"reasoning_effort":"none"}'`，`--samples 3`）→ 统计/复核队列 → `build_vision_dataset.py` → bbox 叠图抽查 → 打包到 Google Drive 的 `MyDrive/qingka_food_lora/`。之后在 `train_qwen35_food_lora.ipynb` 把 `MODE` 设为 `"vision"` 即可直接读这些 Drive 产物（自动查找 `out/vision_labels.auto.csv` 与 `images/`，也可用 `VISION_LABELS` / `VISION_IMAGES` 显式指定）。若脚本还没合进 `main`，把 notebook 里的 `REPO_REF` 设为对应分支或 commit。
3. notebook 默认是试跑档（`ONLY_SEED_MATCHED = True`、`PER_CLASS = 4` ≈ 236 张、`LIMIT = 0`、约 700 次调用 15–20 分钟）；看复核队列和 bbox 叠图没问题后，把 `PER_CLASS` 调到 `10`–`20` 再 Run all 全量跑（改 `ONLY_SEED_MATCHED = False` 则抽全部 208 类）；`--resume` + Drive 上的 `raw/` 支持断线续跑。想让试跑更快校准，可临时设 `LIMIT = 40`（按类号目录排序，会集中在最前面几个类别）。

本机手动串联等价命令（PowerShell，与 notebook 相同）：

```powershell
$env:FOOD_LABEL_API_KEY = "你的 OpenCode Go token"
python tools/food_lora/fetch_chinesefoodnet.py --out-dir build/cfn_subset --only-seed-matched --per-class 10
python tools/food_lora/auto_label.py --images-dir build/cfn_subset/images --out-dir build/cfn_subset/out `
  --base-url https://opencode.ai/inference/go/openai/v1 --model deepseek-v4.1-flash `
  --session-id qingka-cfn-001 --reasoning-effort none --max-tokens 4000 `
  --image-hints build/cfn_subset/image_hints.json --samples 3 --concurrency 6 --resume
python tools/food_lora/build_vision_dataset.py --labels build/cfn_subset/out/vision_labels.auto.csv `
  --images-dir build/cfn_subset/images --out-dir build/cfn_subset/dataset --val-ratio 0.1
```

注意：

- 教师输出是银标：先 100% 人工看 200–300 张校准提示词，之后抽审 10–20% + 全部带 flags 的图；盲标金标集不要用教师输出代替。
- 非食物负样本目前不被 `build_vision_dataset.py` 支持（它要求 `dishes` 非空），先留在复核队列里。
- 密钥只从环境变量读取，`raw/` 与 CSV 不写 Key；`raw/` 会保存教师原文，事后如需清理可单独删除。

---

## 8. 想加自己的数据怎么办

- **加食物/改营养**：直接改 `assets/seed_foods.json`（或复制一份传给 `--seed-foods`），再跑 `build_dataset.py`。`build_dataset.py` 会按新数据重新生成并按新食物名切分。
- **加口语样本（强烈建议）**：在 `build_dataset.py` 之外准备一个 JSONL，格式与 `train.jsonl` 每行相同（`{"id","task","food","messages":[system,user,assistant]}`），追加到 `train.jsonl` 后再训练；或者写一个小脚本调用 `build_dataset` 里的 `chat_sample` / `describe_item` 生成。优先补：带括号菜名的口语说法（`鸡蛋（煮）` ← 「水煮蛋」）、常见外卖套餐、用户真实说过的句子（去标识化）。
- **加合成营养样本**：可以用更强的 LLM 为库外常见菜生成 `profile`/`estimate`/`describe` 样本，但必须人工抽检数值并保留 `assumptions` 与较低的 `confidence`；不要用合成数据覆盖 `seed_foods.json` 的真实值。
- **重新生成与自检**：
  ```bash
  python tools/food_lora/build_dataset.py --out-dir build/food_lora_data
  python -m unittest discover -s tools/food_lora
  ```

---

## 9. 常见问题

| 现象 | 处理 |
|---|---|
| `CUDA out of memory` | `PER_DEVICE_BATCH=1`、`MAX_SEQ_LENGTH=1536`（或 1024）；视觉模式先用 `1×8`（脚本会自动从 `2×4` 回退）并检查 `PREFLIGHT longest_answer_seq_lens` 是否截断答案；确认 `use_gradient_checkpointing="unsloth"`；关掉其他占用显存的单元格 |
| 首次运行很慢 | T4 首次会编译 Mamba/Triton kernel，正常；之后快很多 |
| Colab 断开 / 12 小时限制 | checkpoint 在 Drive；`RESUME=True` 后从「加载模型」重跑到训练；长任务用 Pro+（最多 24 小时） |
| 安装后 import 报错 | 确认版本没被覆盖（`transformers==5.2.0`、`trl==0.22.2`）；必要时 Runtime → Restart session 后从安装重跑 |
| 输出带 markdown 或多余文字 | 看 `strict JSON` 与 `JSON` 两列；补 `describe`/`estimate` 样本、降学习率或加 1 epoch；推理时不要开 thinking |
| 中文菜名被改写 | 数据已强制保留用户菜名；仍出现时补该菜名的 `describe`/`followup` 样本 |
| 导出后效果变差 | 检查推理端 chat template（非思考模式、`<|im_end|>` 为 EOS）；vLLM 需支持 Qwen3.5 的版本 |
| 提示词改了 | 重新跑 `build_dataset.py`（会重新从 `ai_service.dart` 提取并更新 `manifest.json` 的 `prompt_sha256`） |

### GGUF 导出与接入 App「中餐定制 2B」档位

把 LoRA 导出为 App 可直接一键下载的 `Q4_K_M` GGUF（纯文字档，无需 `mmproj`）时，实测踩过三个坑：

1. **Unsloth 合并保存**：用 `FastVisionModel.from_pretrained(adapter_dir)` + `save_pretrained_merged`（`save_method="merged_16bit"`）合并保存后，先用 `AutoTokenizer.from_pretrained("unsloth/Qwen3.5-2B")` 重新 `save_pretrained` 一次合并目录，确保 chat template 干净。
2. **`convert_hf_to_gguf.py` 的 transformers 冲突**：llama.cpp 的 `requirements-convert_hf_to_gguf.txt` 会装 `transformers==4.57.x`，它不认识 Qwen3.5 的 `Qwen3_5Tokenizer`，报 `ValueError: Tokenizer class ... does not exist`；而在训练环境里直接 `transformers==5.2.0` 又可能与系统 `huggingface_hub` 1.x 冲突。稳妥做法是用独立 venv（不动训练环境）：
   ```bash
   uv venv --system-site-packages --python "$(which python3)" /content/gguf_venv
   uv pip install --python /content/gguf_venv/bin/python transformers gguf sentencepiece protobuf
   /content/gguf_venv/bin/python /content/llama.cpp/convert_hf_to_gguf.py merged out-bf16.gguf --outtype bf16
   ```
3. **量化与发布**：cmake 编译 `llama-quantize` 时加 `-DGGML_NATIVE=OFF -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_SERVER=OFF`，只跑 `--target llama-quantize`，量化后算 SHA-256，连同精确字节数、固定 commit revision 固定发布（目前 App 的「中餐定制 2B」档指向下方 LiteRT-LM GPU 包，GGUF 仅作备选）。App 的纯文字档支持多轮一句话记录与菜名估算（`supportsVision = false`），不带视觉投影器。

### 在 App 中加载自定义 GGUF LoRA（2B 主力档）

除了把 LoRA 合并成「中餐定制 2B」档位，App 的「我的 → AI 功能 → 本地模型 → LoRA 微调」还支持一键下载轻卡文本 LoRA，或直接导入 llama.cpp 格式的 GGUF LoRA 适配器（`.gguf`），载入「2B 主力档」时叠加：

- **一键下载（轻卡中餐文本 LoRA）**：页面「LoRA 微调」区的预设卡片（`LocalModelCatalog.textLora`，`LocalModelCatalog.loraPresets`）点「下载并启用」，从 `yousa0624/qingka-food-qwen35-2b-lora-gguf` 下载 `QingKa-Food-Text-LoRA-F16.gguf`（固定 revision `5fb3a40fb4d9061d0a3cd2c3e37804dd1e8da61a`，33,664,640 字节，SHA-256 `d02dfaeed4f782adabd089a409d5956a269b5645599633bced25f168fa21f6a8`），校验后写入 LoRA 槽、自动启用并记录 `presetId`；下载走已选的下载源（默认 hf-mirror.com，失败回退 huggingface.co），可取消，进度显示在卡片上。该文件由 `qingka-food-qwen35-2b-lora` 的 PEFT 适配器转换：

  ```bash
  python llama.cpp/convert_lora_to_gguf.py \
    --base /path/to/Qwen3.5-2B \
    --outtype f16 \
    --outfile QingKa-Food-Text-LoRA-F16.gguf \
    /path/to/qingka-food-qwen35-2b-lora
  ```

  转换脚本为 llama.cpp commit `0376b39f91ade6d482b3a863771cb18114c6fa9e`，输出 `general.architecture=qwen35`、`general.type=adapter`、`adapter.type=lora`、`adapter.lora.alpha=16`，372 个张量（186 个模块 × lora_a/lora_b）；186 个基础张量名与形状已对照 `unsloth/Qwen3.5-2B-GGUF` 的 `UD-Q4_K_XL` 头部核对（如 `blk.0.attn_qkv.weight` `[2048, 6144]`），尚未在 llama.cpp 运行时上做本地推理冒烟。
- **导入本机文件**：入口只接受 `.gguf`（校验 GGUF 文件头，最大 1 GB）；PEFT 的 `lora_adapter/`（safetensors）需先转成 GGUF LoRA：

  ```bash
  git clone https://github.com/ggml-org/llama.cpp
  python llama.cpp/convert_lora_to_gguf.py /content/qingka_food_lora/lora_adapter \
    --base /path/to/Qwen3.5-2B \
    --outtype f16 \
    --outfile qingka-food-lora.gguf
  ```

  `--base` 指向训练所用的同一基座（`unsloth/Qwen3.5-2B` 的本地 HF 目录或可访问的仓库 ID），`--outtype` 可按需用 `f16` / `bf16` / `q8_0`。转换脚本的 transformers 版本若与训练环境冲突，参考上方「GGUF 导出」第 2 条用独立 venv。
- App 内只把适配器叠加到「2B 主力档」（GGUF `UD-Q4_K_XL`），可启用/停用、调整强度（0.1–1.5×，默认 1.0×）；每次调整会释放已载入模型，下次请求按新设置重新载入。视觉微调 2B、中餐定制档（`.litertlm`）与 0.8B 极速档不会应用自定义 LoRA。
- 只支持纯文本 LoRA；视觉 LoRA 的视觉层/投影器权重不能通过 llama.cpp 的文本 LoRA 应用到 GGUF 主模型，需要合并后重新导出为档位（已发布为「视觉微调 2B」档位 `yousa0624/qingka-food-vision-2b-gguf`，路线 3 全模态微调版固定 revision `1f399f704d8cfc70de1d319bb4b7f205d7995fe9`，见上文「视觉 LoRA 量化导出」）。
- 适配器文件复制到 App 私有目录（`local_models/lora/lora_adapter.gguf`），不进入备份/WebDAV 同步，清空本机数据时一并删除。

### LiteRT-LM GPU 包（`.litertlm`）导出与发布

App「中餐定制 2B」档现已改为 LiteRT-LM `.litertlm` 单文件（约 2.0 GB），由社区 [`john-rocky/hf-to-litertlm`](https://github.com/john-rocky/hf-to-litertlm) 的 Qwen3.5 GPU composite 配方把同一个 LoRA 合并模型转换而来：`litert-torch` 固定在 `65aafa499fb696587c7e9abfc9ee15c5a87eda84`（`litert_lm_builder.py` 取自 `fe5c2bd87e53b0c99b1dfef9a55ca68b7022a096`），使用 `qwen35_gpu_composite_int8.json`（通道级对称 int8，`in_proj_a` / `in_proj_b` 保留浮点）、`qwen35_2b_gpu_composite.pbtext` 元数据（4K 上下文，stop token 248044 / 248046）与 `official.pbtext`（`LiteRT-LM@771b06e1` 的 `models/qwen3_5/LlmMetadataProto.pbtext`）。整套转换在 Colab CPU 运行时（12.7 GB RAM）即可完成，不需要 GPU。实测踩坑：

1. **低内存导出 + 独立量化**：`export_hf_lowmem.py` 带 `--apply_gpu_composites=True --cache_length=4096 '--prefill_lengths=[1024,512,256,128,64,32,16,8,4,2,1]' --litert_lm_llm_metadata_override=official.pbtext --experimental_lightweight_conversion=True` 跑完 float 导出后，若在同一进程继续量化，12.7 GB 内存会被 OOM kill（`Killed`）。好消息是 float 的 `raw/tmp*/model.tflite`（7,563,749,216 B）已落盘，可另起进程只调用 `litert_torch.generative.export_hf.core.quantization.quantize_model(float_tflite, qwen35_gpu_composite_int8.json)` 生成 `model_quantized.tflite`（约 2.04 GB），再单独打包 `litert_lm_builder.package_model` 得到 `raw/model.litertlm`。
2. **重打包元数据 / tokenizer 与 fp32 激活**：用 `uvx --from litert-lm-nightly==0.20.0.dev20261103 litert-lm unpack` 解开 `raw/model.litertlm`（**输出目录必须事先不存在**，脚本不能先 `mkdir`），把 `finish/unpacked/LlmMetadataProto.pbtext` 换成 `qwen35_2b_gpu_composite.pbtext`，写入 `Section2_HF_Tokenizer_Zlib.zlib`（`struct.pack('<Q', len(tokenizer.json)) + zlib.compress(...)`），用 `scripts/inline_weights.py pack` 和 `litert-lm pack` 重新打包，最后用 `scripts/set_activation_type.py ... --type fp32` 生成 `model_fp32act.litertlm`。
3. **externalize 必须带 `--tflite-sha256-item`**：新版 nightly 打包会为每个 section 写入 `sha256` 条目，参考脚本里是 `--no-hub --keep-float-inline --tflite-sha256-item --no-smoke`；漏掉该参数时 `sections_check.py` 会报 `NEW section 3 (TFLiteModel): Wrong section hash`。另外：
   - Windows 检出的参考 `.sh` 是 CRLF，直接跑会 `set: pipefail: invalid option name`，先全部转 LF；
   - `sections_check.py` 从 `parents[3]/scripts` 导入 `section_checks`，需把 `section_checks.py` 放到 `repo/scripts/`；
   - 之后 `externalize_repo.sh` 会解压/打包 tensor 并保留 float 权重内联（权重约 1.88 GB externalized）。
4. **conv_state channels-last 重导出**：LiteRT-LM 0.20+ GPU 要求卷积状态为 channels-last。运行 `tools/conv_state/generate.sh <新目录>` 拉取 `schema.fbs` / `header.fbs` / `flatc` 生成 Python API，再用 `reexport.py <staged.litertlm> <最终文件> --direct-state --expect-sha256 <sha> --expect-size <size> --report <json>` 重打包成最终 `.litertlm`。注意最终文件的 SHA-256 每次重打包都会变化（含时间戳等），以流水线产出的 `FINAL.sha256` / `FINAL.size` 为准。
5. **运行时版本不能低于 0.20.1（推荐 0.21.x）**：v0200 包在 `litert-lm` **0.19.1** CLI 上加载时会在 12.7 GB 内存的 Colab CPU 上把进程撑到 ~11.4 GB 后被 SIGKILL（`rc=-9`、无任何输出）；换 `litert-lm` **0.20.1** 与 **0.21.0** 均正常。`llamadart` 0.37.0 内置的 `litert-lm-native` 正是 `v0.21.0-3`。已用 `litert-lm==0.21.0` Python `Engine`（`Backend.CPU(thread_count=4)`、`max_num_tokens=4096`、`top_k=1`、非思考模式）冒烟通过：
   - 「番茄炒蛋」→ `{"name":"番茄炒蛋","grams":200,"calories":280,"protein":18,"fat":18,"carbs":14,"sodium":800}`
   - 「一碗米饭多少热量？」→ `{"name":"一碗米饭","grams":200,"calories":248}`
   - `17 * 23` → `391`
6. **App 侧注意**：`.litertlm` 推理请求不发送 `responseFormat`（llamadart 的 LiteRT-LM JSON Schema 仅对 macOS arm64 CPU 的规范 Qwen3 模板开放，Android 或 qwen3.5 文件名会在生成前抛错），只靠提示词约束 JSON 并由 `AiService` 解析兜底；LiteRT-LM 的 CPU 回退只发生在引擎创建阶段，生成中途失败不会自动切 CPU。NPU 需要按 SoC 打包厂商 dispatch 库，当前 APK 未包含；可在 App 本地模型页「NPU 运行库」导入厂商 `.so`（上限 512 MB），选择「NPU 优先」后本档会先尝试 NPU，失败按 NPU → GPU → CPU 回退。

发布信息：

- 模型仓库：`yousa0624/qingka-food-qwen35-2b-litertlm`（公开）
- 文件名：`QingKa-Food-Qwen3.5-2B-GPU.litertlm`
- 固定 revision：`04111b0fc4862fdbf46121e88143327a04442a63`
- 精确大小：`2,045,526,016` 字节；SHA-256：`ad81cbd01cf3912604d17dd6b5aca2a363e8a6304804c9e08eb6f0dfe58c20be`（已写入 `lib/core/models/local_model.dart` 的 `LocalModelCatalog.custom`，并通过 HF `paths-info` 的 LFS `oid` 与 `hf-mirror.com` HEAD 校验）

---

## 路线 3：端侧解耦 schema + 用户真实照片合训（全模态视觉塔解冻）

端侧拍照已切换为路线 1 的解耦契约：`AiPrompts.localPhotoSystem` + `localPhotoInstruction(ocrText)`，模型只输出 `name` / `alternatives`（≤2 个相近备选）/ `unit` / `quantity` / `grams` / `confidence` / `bbox`，**不再要求模型算 5 项营养数字**（营养由本地食物库按克重换算）。同时 App 内「我的 → 备份与恢复 → 导出微调数据集（含照片 ZIP）」可导出 `qingka-training-export-<timestamp>.zip`（`manifest.json` + `records.jsonl` + `photos/`，每张照片对应一条多菜品记录，含用户确认的菜名、克重、`unit`、`unit_amount`）。

下面脚本已全部就绪并带单元测试，**无需改动 App Dart 代码**即可在拿到用户真实照片 ZIP 后直接一键扩量、全模态训练、CPU 合并并导出新「视觉微调 2B」GGUF。

### 1. 构建解耦数据集并融合用户 ZIP

- `build_dataset.py` 新增 `load_local_photo_prompts(...)`，直接从 `ai_prompts.dart` 提取 `localPhotoSystem` 与 `localPhotoInstruction` 函数（提取不带 OCR / 带 OCR 模板），记录 SHA-256 到 `prompt_sha256`（`localPhotoSystem`、`localPhotoInstruction`、`localPhotoInstructionWithOcrTemplate`），单元测试锁定零漂移。
- `build_db_aligned_dataset.py`：
  - `--photo-schema decoupled`（**CLI 默认**；Python 函数 `photo_schema` 默认仍为 `"legacy"` 以兼容旧测试/旧流程）。`decoupled` 视觉样本统一使用 `localPhotoSystem` + `localPhotoInstruction`，assistant JSON 去掉全部营养字段与 `category`/`assumptions`；`alternatives` 从食物库同品牌/同类目高相关行中选取（最多 2 个，可为空数组，绝不把无品牌菜引向品牌菜/`source='chain'` 连锁商品行、不引入冲突口味，也不输出字面几乎不重叠的同粗类目无关行；品牌纯度按菜名本身判定，不受 `find_local_match` 松散匹配到品牌行的影响）。
  - `--user-export-zip PATH`（可重复传多个 ZIP）：
    - 解析 `records.jsonl` 与 `photos/`（带 zip-slip 防护与内容 SHA-256 去重），图片解压到 `<out-dir>/user_photos/`（样本内图片路径为 `{--image-prefix}/user_photos/<file>`，默认前缀 `/content/vision_images`）；
    - 字段映射：`unit = item.unit or "克"`，`quantity = unit_amount`（`unit == "克"` 或 `unit` 缺失时 `quantity = grams`），`grams` 限制在 1–3000，`confidence = 0.95`，同一照片的所有 `items` 合并进同一个 `dishes` 数组；
    - **按照片隔离切分**：先按 `photo_id` 排序后固定种子 shuffle，对唯一用户照片划分验证集（`--user-val-ratio` 默认 `0.15`）写入独立的 `val_user.jsonl`（**不混入 `val.jsonl` / `val_vision.jsonl`**，且 `val_user` 图片绝不出现在训练集）；剩余训练照片每张生成 1 条 `:base` 原样本 + `--user-oversample`（默认 `8`）条轮转副本（即每张训练照片共 `1 + user_oversample` 条样本）；
    - **OCR 线索增强**：仅对带品牌（含三品王/肯德基/费大厨等常见连锁品牌表）或包装关键词的菜名，按 `--user-ocr-aug-prob`（默认 `0.5`）生成带模拟 OCR 文本（品牌中英文别名 + 去括号品名，如 `KFC 肯德基 黄金鸡块`）的指令副本，其余副本保持无 OCR，避免把纯菜名硬编成不存在的包装文字。
  - `--text-ratio-target` 的分子计入「公共视觉训练样本 + 用户视觉训练样本」，并补偿 `val_text` 留出比例，使训练集内文本占比接近目标值；`manifest.json` 的 `splits.train` 分别给出 `vision` / `user` / `text` 计数。
  - `manifest.json` 与 `alignment_report.json` 均记录 `photo_schema`、`user_photos_count`、`user_train_samples`、`user_val_samples`、`user_ocr_variant_samples` 等统计。

拿到 ZIP 后的一键扩量命令（在仓库根目录执行）：

```bash
python tools/food_lora/build_db_aligned_dataset.py \
  --photo-schema decoupled \
  --labels build/cfn_vision_full/out/vision_labels.auto.csv \
  --images-dir build/cfn_vision_full/images \
  --review-queue build/cfn_vision_full/out/review_queue.csv \
  --image-prefix /content/vision_images \
  --out-dir build/food_lora_full_vision \
  --text-ratio-target 0.35 \
  --user-export-zip /path/to/qingka-training-export-20261229_120000.zip \
  --user-oversample 8 \
  --user-val-ratio 0.15 \
  --user-ocr-aug-prob 0.5
# 也可以只用自己的真实照片（不传 labels 文件）：
python tools/food_lora/build_db_aligned_dataset.py \
  --photo-schema decoupled --labels /nonexistent \
  --user-export-zip /path/to/qingka-training-export.zip \
  --out-dir build/food_lora_user_only
```

### 2. 解冻视觉塔的全模态训练与评测

- `train_remote_vision.py`：
  - 支持 `--finetune-vision-layers` 或环境变量 `QK_FINETUNE_VISION=1`（与 `--language-only-lora` 互斥；传入前者会关闭 `--language-only-lora`）。此时 `finetune_vision_layers=True`、`finetune_language_layers=True`，`Qwen3.5-2B` 共 282 个视觉（96）+ 语言（186）模块一起训练 LoRA。
  - 保留公开 HF 仓 `QK_HF_CKPT_REPO`（强制 `private=False`）每 `QK_SAVE_STEPS`（默认 50）步备份与断点续训（`QK_RESUME=1`）。
  - 评测自动识别 `decoupled`（无营养）与 `legacy`（有营养）gold：统一输出 `schema_valid_rate`、`top1_library_match_rate`（主名命中本地食物库）、`top3_with_alternatives_match_rate`（主名 + `alternatives` 任一命中食物库）、`unit_match_rate`、`grams_mape`；若数据目录存在 `val_user.jsonl`，额外对完整 `val_user.jsonl` 单独跑微调后与基座（`disable_adapter()`）对比，写入 `eval_report.json` 的 `tuned_user` / `base_user` 与 `run_status.json` 的 `tuned_user_overall`。
- `colab_train_driver.py`：
  - 新增 `--finetune-vision`：传入 `QK_FINETUNE_VISION=1`、`QK_LANGUAGE_ONLY_LORA=0` 和 `--finetune-vision-layers`；未显式指定 `--hf-ckpt-repo` 时自动使用公开仓 `yousa0624/qingka-food-vision-2b-lora-full`（`private=False`）。原有 `--data-dir` 与 `--images-zip` 继续支持。
  - **会话与目录隔离**：`--finetune-vision` 默认使用独立会话 `qingka-full-vision` 与独立远端运行目录 `/content/qingka_vision_full_run`（纯语言层为 `qingka-db-lora` 与 `/content/qingka_vision_run`），避免复用纯语言层的 checkpoint 续训或把旧 `lora_adapter` 误当本次产物。也可显式 `--session` / `--per-device-batch` / `--grad-accum` 覆盖。
  - **跨仓复用 `dataset/vision_images.zip`**：切到新仓 `qingka-food-vision-2b-lora-full` 时若仓内无 `dataset/vision_images.zip`（或大小/SHA 不一致），先通过 HF `CommitOperationCopy` 服务端 LFS 复制从公开源仓 `yousa0624/qingka-food-db-aligned-lora` 直接复用（0 字节本地上传、秒级完成）；复制接口不可用时回退原生 LFS `upload_file` 上传本地 `--images-zip`（默认指向 `.claude/worktrees/eloquent-colden-19d5d3/build/cfn_vision_full/vision_images.zip`，与源仓 LFS SHA-256 一致）。
  - 自动打包上传 `<data-dir>/user_photos/` 到 VM 的 `/content/vision_images/user_photos/`（按总字节幂等跳过）；`DATA_FILES` 包含 `val_user.jsonl`；当 `train.jsonl` 只引用 `user_photos/` 图片时自动跳过 212MB 公开图包的上传/拉取。
  - 显存与 OOM 兜底：训练与驱动默认注入 `PYTORCH_CUDA_ALLOC_CONF=expandable_segments:True` 缓解碎片；全模态训练比纯语言层多 96 个视觉模块，T4 15.6GB 若 `batch=2, accum=4` OOM，`train_remote_vision.py` 会捕获 CUDA OOM、**卸载并重载干净基座模型与 collator**（旧实现只置空 trainer 引用，失败模型参数仍被占用显存）、清空本地 checkpoint 后以 `batch=1, accum=8` 从头重跑（`QK_MAX_SEQ_LENGTH` 默认 2048，必要时可降 1536）。

```bash
PYTHONIOENCODING=utf-8 python tools/food_lora/colab_train_driver.py \
  --finetune-vision \
  --data-dir build/food_lora_full_vision \
  --images-zip .claude/worktrees/eloquent-colden-19d5d3/build/cfn_vision_full/vision_images.zip \
  --epochs 2 --save-steps 50
# 只先检查 token 和公开 checkpoint 仓库连通性（private=False）：
PYTHONIOENCODING=utf-8 python tools/food_lora/colab_train_driver.py --finetune-vision --check-hf-only
```

训练完成后 adapter 会自动下载到 `<data-dir>/lora_adapter/`，并备份在公开仓 `final/lora_adapter/`。

### 3. 纯 CPU 合并全模态 LoRA 并导出新 `mmproj-F16.gguf` + `Q4_K_M`

`tools/food_lora/merge_and_export_vision_gguf.py` 把此前散落在 Kaggle scratch 里的合并与量化流程正式固化：

1. **纯 CPU safetensors 合并（不需要 torch / PEFT / GPU）**：内置 numpy safetensors 读写（支持 `BF16` / `F16` / `F32` 与单文件 / `model.safetensors.index.json` 分片），从基座与 `adapter_config.json` 读取 `r`、`lora_alpha`，计算 `scale = alpha / r`，逐模块在 fp32 下算 `W' = W + (B @ A) * scale` 后转回原 dtype（BF16 使用 round-to-nearest-even）。支持 PEFT 前缀重映射（`base_model.model.model.visual...` / `model.language_model...`），校验全部模块都能在基座找到权重；视觉塔模块写入新的 `mmproj`、语言层写入主模型。输出 `<out-dir>/merged_16bit/model.safetensors`（未改动的权重直接字节级复制）并复制 `config.json`、tokenizer 与 `chat_template.jinja` 等配置。
2. **llama.cpp GGUF 导出**：调用 `convert_hf_to_gguf.py` 生成中间 BF16 主模型（`--outtype bf16`）与 F16 视觉投影（`--mmproj --outtype f16`），再用 `llama-quantize ... Q4_K_M` 量化主模型。文件名默认直接读取 `lib/core/models/local_model.dart` 中 `LocalModelCatalog.vision` 的两个 `fileName`。每个产物都会校验 GGUF magic/version/header、计算精确字节数与 SHA-256。
3. **公开上传与 Dart 配置摘要**：`--push-hf-repo` 强制 `create_repo(private=False)` + `update_repo_settings(private=False)` + `repo_info` 检查（若仍为私有则拒绝上传），所有异常与日志均脱敏 token；上传完成后从 `repo_info.sha` 获取固定 commit revision，输出 JSON 摘要与可直接粘贴进 `LocalModelCatalog.vision` 的 Dart 代码片段（含固定 revision 的 HF / hf-mirror URL、`sizeBytes`、`sha256`）。

注意：llama.cpp `convert_hf_to_gguf.py` 需要 torch + transformers（支持 Qwen3.5 的版本，建议独立 venv，见第 9 节「GGUF 导出与接入 App」），`llama-quantize` 需先编译（`cmake -B build -DGGML_NATIVE=OFF -DLLAMA_BUILD_TESTS=OFF ... && cmake --build build --target llama-quantize`）：

```bash
python tools/food_lora/merge_and_export_vision_gguf.py \
  --adapter build/food_lora_full_vision/lora_adapter \
  --base unsloth/Qwen3.5-2B \
  --base-revision fffbc0d8711cf87df6d1f97938c5e50ef94aadc7 \
  --out-dir build/vision_gguf_route3 \
  --llama-cpp-dir build/llama.cpp \
  --converter-python build/gguf_venv/bin/python \
  --push-hf-repo yousa0624/qingka-food-vision-2b-gguf
```

上传并验证 LFS SHA-256 一致后，把脚本输出的 `dart_catalog.dartSnippet` 更新到 `lib/core/models/local_model.dart` 的 `LocalModelCatalog.vision`（若改动了模型契约或提示，同步检查 `AiService` 解析测试与 Golden/冒烟测试），然后按仓库门禁跑 `flutter test` 并提交。

### 4. 在 Kaggle Notebook GPU 上跑全模态训练与 GGUF 导出（推荐，无需本机值守）

`tools/food_lora/kaggle_train_driver.py` + `kaggle_kernel_template.py` 把路线 3 完整搬到 Kaggle Notebook（`.ipynb` 单 cell，自带 `enable_gpu: true`、`enable_internet: true`、`machine_shape: NvidiaTeslaT4`、`-t 43200` 12 小时超时）：

- **隐私与数据**：
  - 本地 `build/food_lora_full_vision/` 的 `train.jsonl` / `val*.jsonl` / `manifest.json` + 代码脚本 + `user_photos/`（打包为顶层 `user_photos.zip`）上传到 **Kaggle 私有数据集**（默认 `<user>/qingka-full-vision-data`），驱动会通过官方 `kagglesdk` `get_dataset` 接口校验 `isPrivate == True` 才会 push kernel。36 张用户照片绝不会传到公开 HF 仓。
  - 222 MB 公共图包不上传 Kaggle 数据集：kernel 启动时直接从公开 HF 仓 `yousa0624/qingka-food-vision-2b-lora-full` 的 `dataset/vision_images.zip` 下载解压到 `/kaggle/working/vision_images/`。
  - jsonl 内嵌图片路径在 VM 端统一重写为 `/kaggle/working/vision_images/...`（自动兼容本机 Git Bash 的 `C:/Program Files/Git/content/...` 前缀污染），落盘前预检缺失图片数必须为 0。
- **HF Token 传递**：默认通过**另一个独立的 Kaggle 私有 secret 数据集**（`<user>/qingka-route3-hf-token`，只含 `hf_token.txt`）挂载；若账号在 Kaggle Secrets 中配置了 `HF_TOKEN`，kernel 也会优先尝试 `UserSecretsClient().get_secret("HF_TOKEN")`。token 只写进 kernel 进程内存 `os.environ["HF_TOKEN"]`，不嵌入 notebook 源码、不写入 `/kaggle/working` 文件，日志输出统一脱敏。
- **训练与产物公开开源**：
  - `QK_FINETUNE_VISION=1`、`QK_EPOCHS=2`、batch `2×4`（T4 OOM 自动重载干净基座改 `1×8` 从头重跑）、`MAX_SEQ_LENGTH=2048`、`save_steps=50`、`QK_RESUME=1`。
  - checkpoint（每 50 步，远端只保留最新 2 个）和最终 `lora_adapter/`、`eval_report.json`、`artifacts.zip` 全部上传到公开 HF 仓 `yousa0624/qingka-food-vision-2b-lora-full`（`private=False`）。因此即使 Kaggle 12 小时会话超时中断，也可直接重新 push kernel（`QK_RESUME=1`）从 HF 最新 checkpoint 续训。
  - 训练成功后同一 kernel 自动编译固定 commit 的 llama.cpp `llama-quantize`、纯 CPU 合并 safetensors 并导出 `mmproj-F16.gguf` + `Q4_K_M`，上传到公开 GGUF 仓 `yousa0624/qingka-food-vision-2b-gguf`（`private=False`；覆盖仓库 HEAD 的同名文件，App 固定 revision 已随路线 3 导出更新为 `1f399f70...`）。导出阶段失败不会丢失已先传到 `final/` 的 LoRA adapter。

本机前置条件：安装 `kaggle` 包（`pip install kaggle`），凭证支持 `~/.kaggle/kaggle.json`、`~/.kaggle/access_token`（`KGAT_` 令牌）或环境变量 `KAGGLE_API_TOKEN`；HF token 放 `HF_TOKEN` 环境变量或 `~/.cache/huggingface/token`。统一用 `[sys.executable, "-m", "kaggle", ...]` 调用，不依赖 `kaggle.exe` 在 PATH 中。

```bash
# 1) 一键打包私有数据集（+ secret 数据集）并 push kernel 启动（确认进入 QUEUED/RUNNING 后返回，不阻塞）
PYTHONIOENCODING=utf-8 python tools/food_lora/kaggle_train_driver.py \
  --data-dir build/food_lora_full_vision \
  --epochs 2 --save-steps 50

# 2) 只生成本地 gitignored 目录 build/kaggle_full_vision/（dataset/、secret_dataset/、kernel/）不上传
python tools/food_lora/kaggle_train_driver.py --prepare-only

# 3) 单次查看 kernel 状态 + 公开 HF 仓已同步的 checkpoint 步数
python tools/food_lora/kaggle_train_driver.py --status

# 4) 持续轮询直到 COMPLETE / ERROR / CANCELED，终态自动把 kaggle kernels output 拉到 build/kaggle_full_vision/output/
PYTHONIOENCODING=utf-8 python tools/food_lora/kaggle_train_driver.py --status --wait --poll-interval 180
```

上传完成后 GGUF 的固定 commit revision、字节数和 SHA-256 会写入 `vision_gguf_route3/export_summary.json`（同时 kernel 日志与 HF GGUF 仓可直接核对），再把 `dart_catalog` 片段更新到 `LocalModelCatalog.vision` 并跑 Flutter 门禁。本轮路线 3 产物已发布到公开仓库 `yousa0624/qingka-food-vision-2b-gguf`（固定 revision `1f399f704d8cfc70de1d319bb4b7f205d7995fe9`，`private: false`）：`QingKa-Food-Vision-2B-Q4_K_M.gguf`（1,322,982,240 字节，SHA-256 `0c170e6c7db21b837d8d9f6f080cdd9671a510e8358d280e45ef7dd813119690`）与新视觉塔 `QingKa-Food-Vision-2B-mmproj-F16.gguf`（668,227,040 字节，SHA-256 `22aae29be8506899939121faaa7890778079d93c0e59d8897bd6e1f8778d8561`），已回填 `LocalModelCatalog.vision` 并核对 HF / hf-mirror 直链返回 200 且 `Content-Length` 一致。

---

## 10. 参考

- Qwen3.5-2B 模型卡：https://huggingface.co/Qwen/Qwen3.5-2B
- Unsloth Qwen3.5 微调文档：https://unsloth.ai/docs/models/qwen3.5/fine-tune
- Unsloth 官方 Qwen3.5-2B Vision notebook：https://colab.research.google.com/github/unslothai/notebooks/blob/main/nb/Qwen3_5_(2B)_Vision.ipynb
- Unsloth notebooks 仓库：https://github.com/unslothai/notebooks
- Google Colab FAQ（配额/会话/后台执行）：https://research.google.com/colaboratory/faq.html
- Google AI 套餐（含 Colab CU）：https://one.google.com/about/google-ai-plans/
- Google Colab CLI（当前 GPU 列表）：https://github.com/googlecolab/google-colab-cli
- 轻卡 AI 提示词与解析：`lib/core/services/ai_service.dart`（第 925–984 行提示词，第 352–573 行解析器）
- 轻卡本地食物库：`assets/seed_foods.json`
