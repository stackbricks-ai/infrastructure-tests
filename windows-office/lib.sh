# Helpers for the Windows office. They run on a machine that reaches the Proxmox host as "ssh lenovo".
H=${H:-lenovo}
# win ID 'powershell text': runs it inside the Windows machine through the guest agent and prints what it wrote.
win(){ local id=$1 b; b=$(printf '%s' "\$ProgressPreference='SilentlyContinue'; $2" | iconv -t UTF-16LE | base64 -w0)
  ssh -n "$H" "qm guest exec $id --timeout ${T:-600} -- powershell -NoProfile -NonInteractive -EncodedCommand $b" | jq -r '(."out-data" // "") + (."err-data" // "" | if . != "" then "ERR: " + . else "" end)' | tr -d '\r'; }
# up ID: waits until the guest agent answers
up(){ for i in $(seq ${2:-240}); do ssh -n "$H" "qm agent $1 ping" >/dev/null 2>&1 && return 0; sleep 10; done; return 1; }
# make ID NAME MEMORY: a new machine that installs itself from the two discs and the answer file
make(){ local id=$1 name=$2 mem=$3 d; d=$(mktemp -d); sed -e "s/NAME/$name/" -e "s|PASSWORD|$PASS|g" autounattend.xml > "$d/autounattend.xml"
  tar -C "$d" -c autounattend.xml | ssh "$H" "rm -rf /tmp/answer-$id && mkdir /tmp/answer-$id && tar -x -C /tmp/answer-$id && genisoimage -quiet -J -r -V ANSWER -o /var/lib/vz/template/iso/answer-$id.iso /tmp/answer-$id && rm -rf /tmp/answer-$id"; rm -rf "$d"
  ssh "$H" "set -e
    qm create $id --name $name --ostype win11 --bios seabios --machine q35 --cpu host --cores 2 --memory $mem --agent 1 --onboot 0 \
      --net0 e1000,bridge=vmbr0 --sata0 local-lvm:40,discard=on,ssd=1 --ide0 local:iso/winserver2025-eval.iso,media=cdrom \
      --ide1 local:iso/virtio-win.iso,media=cdrom --ide2 local:iso/answer-$id.iso,media=cdrom --boot 'order=sata0;ide0' --vga std
    qm start $id"; }
# put ID FILE FOLDER: copies a small text file into the Windows machine, in pieces that fit a command line
put(){ local id=$1 f=$2 dir=$3 name; name=$(basename "$f"); win "$id" "New-Item -ItemType Directory '$dir' -Force | Out-Null; Remove-Item '$dir\\$name' -ErrorAction SilentlyContinue" >/dev/null
  base64 -w 4000 "$f" | while read -r piece; do win "$id" "\$b = [Convert]::FromBase64String('$piece'); \$s = [IO.File]::Open('$dir\\$name', 'Append'); \$s.Write(\$b, 0, \$b.Length); \$s.Close()" >/dev/null; done; }
