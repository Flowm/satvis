# Shared by capture and validation. Device name, simulator type override,
# hinge, App Store display type and captioned pixel dimensions.
devices="iPhone 18 Pro|||IPHONE_61|1206x2622
iPhone 18 Pro Max|||IPHONE_67|1320x2868
iPhone Duo||closed|IPHONE_DUO|1398x2034
iPhone Duo open|iPhone Duo|open|IPHONE_DUO|2853x2007,2007x2853
iPad Pro 13-inch (M5)|||IPAD_PRO_3GEN_129|2064x2752"
# The capture uses a 1280 by 800 point window. Also accept 1440 by 900 at either scale.
desktop="Mac|||DESKTOP|1280x800,1440x900,2560x1600,2880x1800"

# Test suffix, featured bookmark, caption, seconds for tiles on the Mac.
shots="1Globe|Weather satellites|Watch satellites orbit live|20
2Sky|Sky over Lauterbrunnen|Find satellites in your sky|60
3ISS|Follow the ISS|Follow the ISS in orbit|20"

# sips reads the file's actual format, even for a JPEG named .png.
check_shot() {
  if [ ! -s "$1" ]; then
    echo "Missing $1" >&2
    return 1
  fi
  info=$(sips -g pixelWidth -g pixelHeight -g hasAlpha -g format "$1" |
    awk '/pixelWidth:/ {w=$2} /pixelHeight:/ {h=$2} /hasAlpha:/ {a=$2} /format:/ {f=$2}
         END {print w "x" h, a, f}')
  size=${info%% *}
  if [ "$info" = "$size no png" ]; then
    case ",$2," in *",$size,"*) return 0 ;; esac
  fi
  echo "$1 must be an opaque PNG without alpha at $2 (got $info)" >&2
  return 1
}
