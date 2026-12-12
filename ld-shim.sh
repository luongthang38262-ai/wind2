#!/bin/bash
# ld shim：把 theos 的旧式 Apple ld64 参数翻译成 ld64.lld 认识的新式写法
out=()
while [ $# -gt 0 ]; do
  a="$1"
  case "$a" in
    -mllvm)
      if [ $# -ge 2 ]; then shift 2; else shift; fi
      continue ;;
    -mllvm=*)
      shift; continue ;;
    -multiply_defined)
      if [ $# -ge 2 ]; then shift 2; else shift; fi
      continue ;;
    -lroot_oldabi|-lroot)
      shift; continue ;;
    -iphoneos_version_min|-mios_version_min|-miphoneos-version-min)
      if [ $# -ge 2 ]; then
        out+=("-platform_version" "ios" "$2" "$2"); shift 2
      else
        shift
      fi
      continue ;;
    -dylib_install_name)
      if [ $# -ge 2 ]; then out+=("-install_name" "$2"); shift 2; else shift; fi
      continue ;;
  esac
  out+=("$a"); shift
done
echo "LD-ARGS: ${out[*]}" >> /tmp/ld.log
exec @LLDTOOL@ @FLAVOR@ "${out[@]}"
