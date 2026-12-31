#!/bin/bash
# The overlay's omarchy-boot-cmdline against a fake grubby: groups, scratch
# directories, and the refusal when booted into a snapshot.
#   bash fedora/tests/boot-cmdline.sh [-v]
set -u; [[ ${1:-} == -v ]] && V=1
h=$(cd "$(dirname "$0")/../overlay/bin" && pwd)/omarchy-boot-cmdline; d=$(mktemp -d); trap 'rm -rf $d' EXIT
mkdir -p $d/bin; echo "root=x rootflags=subvol=root quiet" > $d/cmdline
cat > $d/bin/grubby <<'G'
#!/bin/bash
echo "$*" >> "$LOG"; [[ ${FAIL:-0} == 1 ]] && exit 1; exit 0
G
chmod +x $d/bin/grubby
export LOG=$d/log OMARCHY_BOOT_SYSTEM_DROPINS=$d/limine OMARCHY_BOOT_LIMINE_DROPINS=$d/limine OMARCHY_BOOT_GRUBBY=$d/bin/grubby OMARCHY_BOOT_PROC_CMDLINE=$d/cmdline OMARCHY_BOOT_ROOT_FSTYPE=btrfs
fail=0; check(){ if eval "$2"; then [[ ${V:-} ]] && echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }
last(){ tail -1 $LOG 2>/dev/null; }
$h set gpu ttm.pages_limit=100
check "set adds via grubby" '[[ $(last) == "--update-kernel=ALL --args=ttm.pages_limit=100" ]]'
check "get reads group" '[[ $($h get gpu) == ttm.pages_limit=100 ]]'
check "drop-in in upstream format" 'grep -qx "KERNEL_CMDLINE\[default\]+=\" ttm.pages_limit=100\"" $d/limine/gpu.conf'
$h set gpu ttm.pages_limit=200
check "change removes old, adds new" '[[ $(last) == "--update-kernel=ALL --remove-args=ttm.pages_limit=100 --args=ttm.pages_limit=200" ]]'
$h set other ttm.pages_limit=200 foo=1
$h unset gpu
check "unset keeps a param another group sets" '[[ $(last) == "--update-kernel=ALL --args=ttm.pages_limit=200 foo=1" ]] && [[ ! -e $d/limine/gpu.conf ]]'
n=$(wc -l < $LOG); $h unset gpu
check "unset of absent group calls nothing" '[[ $(wc -l < $LOG) == $n ]]'
check "get of absent group prints nothing" '[[ -z $($h get gpu) ]]'
$h set psr a=1 b=2; n=$(wc -l < $LOG); $h unset psr --if-exact a=1; rc=$?
check "unset --if-exact keeps a group that differs" '[[ $rc == 0 && -e $d/limine/psr.conf && $(wc -l < $LOG) == $n ]]'
$h unset psr --if-exact a=1 b=2
check "unset --if-exact removes an exact match" '[[ $(last) == "--update-kernel=ALL --remove-args=a=1 b=2" && ! -e $d/limine/psr.conf ]]'
$h unset psr --if-exact a=1; check "unset --if-exact of absent group is quiet" '[[ $? == 0 ]]'
$h unset psr --if-exact 2>/dev/null; check "unset --if-exact needs parameters" '[[ $? == 2 ]]'
echo "root=x rootflags=subvol=/.snapshots/12/snapshot ro" > $d/cmdline
n=$(wc -l < $LOG); $h set gpu x=1 2>/dev/null; rc=$?
check "snapshot (cmdline): set refused, nothing written" '[[ $rc == 1 && ! -e $d/limine/gpu.conf && $(wc -l < $LOG) == $n ]]'
$h set other ttm.pages_limit=200 foo=1; rc=$?
check "snapshot: same values is a quiet no-op" '[[ $rc == 0 && $(wc -l < $LOG) == $n ]]'
$h unset other 2>/dev/null; rc=$?
check "snapshot: unset refused, group kept" '[[ $rc == 1 && -e $d/limine/other.conf ]]'
echo "root=x quiet" > $d/cmdline; OMARCHY_BOOT_ROOT_FSTYPE=overlay $h set gpu x=1 2>/dev/null; rc=$?
check "snapshot (overlay root): refused" '[[ $rc == 1 && ! -e $d/limine/gpu.conf ]]'
FAIL=1 $h set gpu x=1 2>/dev/null; rc=$?
check "grubby failure: nonzero, group not written" '[[ $rc != 0 && ! -e $d/limine/gpu.conf ]]'
$h set 'bad name' x=1 2>/dev/null; check "invalid name rejected" '[[ $? == 2 ]]'
$h set gpu 'a="b"' 2>/dev/null; check "quotes rejected" '[[ $? == 2 ]]'
echo "root=x quiet" > $d/cmdline
n=$(wc -l < $LOG); OMARCHY_BOOT_LIMINE_DROPINS=$d/scratch $h set amd-gpu-memory ttm.pages_limit=5; rc=$?
check "scratch dir: files only, no grubby" '[[ $rc == 0 && $(wc -l < $LOG) == $n && -e $d/scratch/amd-gpu-memory.conf ]]'
check "scratch dir: get works" '[[ $(OMARCHY_BOOT_LIMINE_DROPINS=$d/scratch $h get amd-gpu-memory) == ttm.pages_limit=5 ]]'
exit $fail
