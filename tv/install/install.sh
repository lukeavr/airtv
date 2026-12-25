# Runs on the TV over SSH, which reads this file as input, so no command here may read input itself.
# Installs /tmp/airtv.ipk and removes the old test app.
stop_service() {
  for d in /proc/[0-9]*; do
    if tr "\0" " " < "$d/cmdline" 2>/dev/null | grep -q "$1"; then kill "${d#/proc/}" 2>/dev/null; fi
  done
}
LOG=/tmp/airtv-install.log

if [ -d /media/developer/apps/usr/palm/applications/com.airtv.test ]; then
  stop_service "com[.]airtv[.]test[.]service"
  luna-send -i 'luna://com.webos.appInstallService/dev/remove' '{"id":"com.airtv.test","subscribe":true}' > /dev/null 2>&1 < /dev/null &
  P=$!
  sleep 6
  kill $P 2>/dev/null
fi

# An updated service only starts once the old one has stopped.
stop_service "app[.]airtv[.]tv[.]service"
rm -f $LOG
luna-send -i 'luna://com.webos.appInstallService/dev/install' '{"id":"app.airtv.tv","ipkUrl":"/tmp/airtv.ipk","subscribe":true}' > $LOG 2>&1 < /dev/null &
P=$!
i=0
while [ $i -lt 60 ]; do
  if grep -qi '"installed"' $LOG; then break; fi
  if grep -qi 'errorText\|errorReason\|install failed' $LOG; then break; fi
  sleep 1; i=$((i+1))
done
kill $P 2>/dev/null
if grep -qi '"installed"' $LOG; then echo AIRTV-INSTALLED; else echo AIRTV-INSTALL-FAILED; cat $LOG; fi
rm -f /tmp/airtv.ipk $LOG
