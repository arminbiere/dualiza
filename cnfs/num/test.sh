#!/bin/sh

# Regression tests for the non-GMP big number code in 'num.c'.  These
# CNFs have model counts above 2^32 and are thus too expensive for the
# primal engine ('--no-dual'), which is why they are not in '../'.
# See 'README.md' in this directory for details.
#
# Each CNF starts with two comment lines giving the expected model count
# ('c count <n>') and the options that trigger the bug ('c options ...').
# Every file is checked with the default configuration, the BDD engine
# ('-b') and its own options.

cd `dirname $0`

dualiza=../../dualiza
[ -f $dualiza ] || { echo "$0: can not find '$dualiza'"; exit 1; }

tmp="/tmp/dualiza-num-test-$$"
trap "rm -f $tmp" 0 2

failed=0
for cnf in *.cnf
do
  expected="`sed -n -e 's,^c count ,,p' $cnf`"
  options="`sed -n -e 's,^c options *,,p' $cnf`"
  [ "$expected" ] || { echo "$0: no 'c count' line in '$cnf'"; exit 1; }
  first=""; second=""
  for args in "" "-b" "$options"
  do
    case "$args" in   # skip duplicates
      "") [ "$first" ] && continue; first=yes;;
      -b) [ "$second" ] && continue; second=yes;;
    esac
    $dualiza $args $cnf > $tmp 2>&1
    status=$?
    res="`tail -1 $tmp`"
    case $status in
      0|10|20) ;;
      *) echo "$0: '$dualiza $args $cnf' failed with exit code $status"
         cat $tmp
         exit 1;;
    esac
    if [ "$res" = "$expected" ]
    then
      echo "$dualiza $args $cnf: $res"
    else
      echo "$dualiza $args $cnf: $res (expected $expected)"
      failed=1
    fi
  done
done
exit $failed
