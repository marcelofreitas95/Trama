"""Render the Trama waveform and speech bubble. Run with Python and Pillow."""
import json
from pathlib import Path
from PIL import Image, ImageDraw

root = Path(__file__).resolve().parents[1]
ios = root / "ios/Runner/Assets.xcassets"
res = root / "android/app/src/main/res"
size = 2048
base = Image.new("RGB", (1, size))
for i in range(size):
    t = i / size
    base.putpixel((0, i), tuple(round(a*(1-t)+b*t) for a,b in zip((9,178,133),(0,96,92))))
base = base.resize((size, size))
symbol = Image.new("RGBA", base.size)
draw = ImageDraw.Draw(symbol)
def box(*args):
    return tuple(round(x*size/100) for x in args)

draw.rounded_rectangle(box(15,18,85,75), radius=round(.226*size), fill="white")
draw.polygon([box(29,64), box(24,86), box(55,70)], fill="white")
for x,top,bottom in [(30,43,51),(40,34,60),(50,27,66),(60,38,55),(70,45,51)]:
    draw.line([box(x,top+3),box(x,bottom-3)],width=round(.064*size),fill="#007d6a")
    for y in (top+3,bottom-3):
        draw.ellipse(box(x-3.2,y-3.2,x+3.2,y+3.2),fill="#007d6a")
draw.ellipse(box(66.5,33,73.5,40),fill="#00b17b")
base.paste(symbol,mask=symbol)
rounded = base.convert("RGBA")
mask = Image.new("L",base.size)
ImageDraw.Draw(mask).rounded_rectangle((0,0,size-1,size-1),radius=round(.25*size),fill=255)
rounded.putalpha(mask)

def save(image, path, width):
    path.parent.mkdir(parents=True,exist_ok=True)
    image.resize((width,width), Image.Resampling.LANCZOS).save(path,optimize=True)

save(rounded,root/"assets/trama.png",384)
icons = ios/"AppIcon.appiconset"
for entry in json.loads((icons/"Contents.json").read_text())["images"]:
    width = round(float(entry["size"].split("x")[0])*int(entry["scale"][0]))
    save(base,icons/entry["filename"],width)
for scale in [1,2,3]:
    name = "LaunchImage" + (f"@{scale}x" if scale>1 else "") + ".png"
    save(rounded,ios/"LaunchImage.imageset"/name,96*scale)
foreground = Image.new("RGBA",base.size)
small = symbol.resize((1560,1560), Image.Resampling.LANCZOS)
foreground.paste(small,(244,244))
for density,scale in zip(["mdpi","hdpi","xhdpi","xxhdpi","xxxhdpi"],[1,1.5,2,3,4]):
    directory = res/("mipmap-"+density)
    save(rounded,directory/"ic_launcher.png",round(48*scale))
    save(rounded,directory/"launch_image.png",round(96*scale))
    save(foreground,directory/"ic_trama_foreground.png",round(108*scale))
