# TrackCrate 的曲目版本排序测试

2026 年 12 月 24 日 · Mac 本地构建 · Apple 美国区目录

这次检验的是给出歌名和版本要求后，应用能不能把目标录音排到前面。20 组预选样本都在返回的目录中找到了目标。目录原顺序有 3 组首选命中、11 组进入前三。本地排序后这两项均为 20 组。20 次排序合计约 96 毫秒，不含网络等待。排序测试只读取了曲目信息，模型请求为零。

## 如何复现

在项目根目录运行 `make test-catalog-live`。程序逐条查目录，每次最多取 18 条，两个排序使用完全相同的候选。“附加线索”仅用于本地排序。以 [CatalogBenchmark.swift](../Tests/CatalogBenchmark.swift) 预先列出的曲目 ID 为答案，部分录音接受多个发行条目。目录内容或排序会随时间变化。目标消失时程序会单独标出，并报告实际可评的样本数。

| 目录关键词 | 附加线索 | 原顺序 | 本地排序 |
| --- | --- | ---: | ---: |
| Hotel California Eagles | 1994 MTV 现场 | 2 | 1 |
| 告白氣球 周杰倫 | 2016 和 LOKEY 合唱的现场 | 2 | 1 |
| 海闊天空 Beyond | 海阔天空，2003 年的现场版 | 17 | 1 |
| Bad Guy Billie Eilish | Billie Eilish 2019 年的独唱原版 | 1 | 1 |
| Viva La Vida Coldplay | Live in Paris | 3 | 1 |
| Take On Me a-ha | Kygo 混音 | 12 | 1 |
| Hallelujah | Jeff Buckley 的版本 | 2 | 1 |
| Shape of You Ed Sheeran | 木吉他 Acoustic 版 | 5 | 1 |
| Blinding Lights The Weeknd | 2019 原版，不要混音也不要现场 | 4 | 1 |
| Fast Car | Passenger 翻唱 | 5 | 1 |
| 天空之城 久石讓 | Carrying You，井上杏美 Azumi Inoue 演唱 | 5 | 1 |
| Rolling in the Deep Adele | 找 Linkin Park 现场翻唱 | 10 | 1 |
| Summertime Sadness Lana Del Rey | Cedric Gervais Remix | 2 | 1 |
| Numb Linkin Park | Live in Texas | 2 | 1 |
| Fix You Coldplay | 2005 的录音室版本 | 1 | 1 |
| 青花瓷 | 琵琶演奏版 | 8 | 1 |
| River Flows in You Yiruma | Yiruma 的管弦乐版 | 3 | 1 |
| 夜空中最亮的星 | 张杰的现场版，2014 | 2 | 1 |
| 昨日重現 | 乔维怡的伴奏 | 12 | 1 |
| Someone Like You Adele | Adele 2011 录音室版 | 1 | 1 |

## 结果的适用范围

样本根据已知的目录结果选择，故意覆盖现场、翻唱、混音、艺人别名和同名曲目。这是开发过程中用的回归测试，不能估算陌生视频的找歌成功率。目标没有进入前 18 条时，本地排序无法把它找回来。仅凭发行年份也无法确认演出时间。

另用离线测试覆盖版本缺失、明确排除某个版本、时间标注冲突、多个分 P、取消和断网。在独立界面测试中还发现，Agent 可能混淆视频的时间点和整首曲长。当前应用先定位片段，再分别标明视频起点和曲目时长。若模型推断的版本缺少匹配标记，应用会提示人工核实。
