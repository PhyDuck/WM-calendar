#!/bin/bash
cd "$(dirname "$0")" || exit 1
if [ ! -f app/server.pl ]; then echo "请先把压缩包完整解压，再双击这个文件。"; read -r; exit 1; fi
[ -x /usr/bin/perl ] || { echo "这台 Mac 没有自带的 Perl，启动不了。"; read -r; exit 1; }
/usr/bin/perl app/server.pl || { echo; echo "程序已退出，按回车键关闭。"; read -r; }
