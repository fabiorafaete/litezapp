## Rules for link videos played inside a chat. They depend on no window: ui/web_video.nim (WebView2) and
## ui/link_video_rows.nim and ui/link_video_player.nim draw them, and core/video_title_fetcher.nim asks the network for the title.
## This module gathers the video_ modules for who needs several.

import video_filter, video_links, video_pages, video_scripts, video_titles

export video_filter, video_pages, video_scripts, video_titles
export video_links except jsStr, caminhoDe
