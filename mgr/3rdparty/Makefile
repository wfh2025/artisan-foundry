ART_ROOT               := $(abspath $(CURDIR))
.DEFAULT_GOAL          := help

help:  ## 打印帮助
	@awk 'BEGIN {FS = ":.*##"; printf "\n\Usage:\n  make \033[36m\033[0m\n\nTargets:\n"} /^[a-zA-Z_-]+:.*?##/ { printf "  \033[36m%-10s\033[0m %s\n", $$1, $$2 }' $(MAKEFILE_LIST)
dbg: pretty                             ## 调试
	${ART_ROOT}/3rdparty.sh dbg 
pretty: 								## 格式化
	${ART_ROOT}/../../artisan.sh pretty
.PHONY: pretty dbg