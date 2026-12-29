# .tccatalog 曲库格式

一个曲库是一个 `名称.tccatalog` 文件夹，在访达里显示成单个文件。里面只有 `catalog.sqlite3`，音频留在音乐文件夹里。

```
音乐/
├── 我的曲库.tccatalog/
│   └── catalog.sqlite3
└── BGM/                  ← 音乐文件夹，路径记在曲库里
    └── 歌名 [ID]/
        ├── 歌名 [ID].opus
        └── track.json
```

音乐文件夹和曲库放在同一处时，记相对路径。歌曲文件记的是绝对路径。两个一起搬到或复制到别的磁盘后，TrackCrate 下一次扫描会先把旧路径换成新路径，备注和“已移除”的记录都跟着走。大小和内容都对得上才算同一个文件，只是同名的会当成另一首歌。在那之前，表里还是旧路径。

## 给 AfterFrame 读取的部分

下面这些表沿用 AfterFrame `.afcatalog` 的表名、列名和取值，对应它的 schema 17。TrackCrate 只写其中的音频。

| 表 | 内容 |
| --- | --- |
| `catalog_info` | 一行，`schema_version` 为 17 |
| `assets` | 每个音频文件一行，`asset_type` 为 `audio` |
| `asset_files` | 文件路径，`role` 为 `primary` |
| `image_lookup_registry` | 每个文件一行 `unmatched`，AfterFrame 的列表靠它显示素材 |
| `asset_tags` | 文件的标签。`source` 为 `ai` 或 `user` 的是歌曲标签，来自 `tc_track_tags`，歌的每个文件都有。`file` 是写在文件里的风格 |
| `tag_groups`、`tag_groups_deleted` | 标签分组。写入 AfterFrame 的 13 个内置分组，编号和顺序相同 |
| `tags` | 每个标签一行。`group_id` 是曲风、情绪、场合等所属分组，没有合适的为空 |
| `tag_aliases` | 标签的另一种语言写法，例如 `jazz` 指向 `爵士` |
| `collections`、`collection_items` | 歌单，`kind` 是 `manual`。`collection_items` 里是歌单中已下载歌曲的文件，每首歌一个，取第一个还在磁盘上的。没下载的歌和顺序在 `tc_playlist_tracks` |
| `deleted_files` | 从曲库移除、但文件仍在的歌，扫描时不会再加回来 |

- `fingerprint` 是文件前后各 64 KB、`head-tail` 和文件大小的 SHA-1，不超过 64 KB 的文件只读一次。`asset_id` 是 `audio_` 加上 `指纹:路径` 的 SHA-1 前 24 位。两者都与 AfterFrame 自己算出来的相同。
- `asset_id` 在文件第一次入库时生成，以后移动、改名或改内容都不变，所以不能拿当前路径去校验它。
- `canonical_path` 是解析过符号链接的绝对路径。
- `metadata_json` 有 `title`、`has_audio`、`file_size` 和 `modified_time`，以及可选的 `artist`、`album`、`duration`。不知道的项不写。`trackcrate` 一项是我们自己的扫描缓存，读取时忽略。
- `stem_key` 等于 `normalized_stem`。AfterFrame 用它给照片配对 RAW，音频用不到。
- `exists_on_disk` 为 0 表示最近一次扫描没找到这个文件。

读取方要注意：

- **只读**。TrackCrate 随时可能写入，请先复制 `catalog.sqlite3` 再打开。
- 数据库用回滚日志，写入时短暂出现 `catalog.sqlite3-journal`，这时稍后重试。不使用 WAL。
- `tc_info` 里的 `catalog_uuid` 是曲库的固定标识，改名或搬家都不变。
- `format_version` 比自己认识的大时，不要读。如果旁边有 `-journal` 或 `-wal` 文件，请在副本上检查，因为 SQLite 一打开就会处理它们。TrackCrate 自己也这样做，不会改动更新版本的曲库。

## TrackCrate 自己的部分

| 表 | 内容 |
| --- | --- |
| `tc_info` | `format_version`、`catalog_uuid`、`music_folder`，以及 `music_root`：上次扫描时音乐文件夹的绝对路径，用来发现搬家 |
| `tc_tracks` | 每首歌一行：歌名、艺人、专辑、备注、版本链接、发现来源、排序和加入时间 |
| `tc_track_tags` | 歌曲的标签，没下载的歌也有。`tag`、`source` 和 `created_at` 与 `asset_tags` 的同名列含义相同。标签用小写，常见的统一成中文写法 |
| `tc_tag_runs` | 已经请 Agent 找过标签的歌，不会再自动找。`artist` 为 1 的也问过艺人 |
| `tc_playlist_tracks` | 歌单里有哪些歌，按 `position` 排。`collection_id` 指向 `collections`，没下载的歌也在里面。早期的曲库没有这张表，第一次建歌单时加上 |
| `tc_track_files` | 歌和文件的对应关系。没有对应文件的歌就是“未下载” |

`sources_json` 是数组，每项有 `caption`，以及可选的 `link` 和 `seconds`（来源视频里的秒数）。

早期的曲库没有标签分组、别名和 `tc_track_tags`、`tc_tag_runs` 这几张表，第一次写标签时加上。

## 在 AfterFrame 里导入

AfterFrame 从 [#767](https://github.com/YIWANG3/AfterFrame/pull/767) 起可以导入曲库，也就是 0.5.31 之后的版本。在 Mac 上点 **文件 → 从其他图库导入与同步…**，选 TrackCrate。

- 歌曲留在原处，标签一起导入。歌单成为合集，里面是已下载的歌。
- 之后可以再次检查变化。`asset_id` 不变，移动过的歌还是同一个素材。
- 备注、来源链接、没下载的歌和歌单内的顺序不导入。AfterFrame 不支持的格式（如 AIFF）会跳过。
