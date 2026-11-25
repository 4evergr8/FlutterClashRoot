#!/system/bin/sh
ui_print "==> 开始自定义安装: ClashRoot"


OLD_PATH="/data/adb/modules/ClashRoot"
mkdir -p "$MODPATH/config"

ui_print "恢复 config 文件夹"
cp -rf "$OLD_PATH/config" "$MODPATH/"

for FILE in data.yaml config.yaml; do
    if [ -f "$OLD_PATH/$FILE" ]; then
        ui_print "恢复 $FILE"
        cp -f "$OLD_PATH/$FILE" "$MODPATH/"
    fi
done


chmod +x "$MODPATH/clash"
rm -f "$MODPATH/customize.sh"

ui_print "安装完成"