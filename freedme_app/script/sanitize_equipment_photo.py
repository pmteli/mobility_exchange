"""Decode only JPEG/PNG, orient, resize and re-encode pixels without metadata."""
import sys, warnings, resource
from PIL import Image, ImageOps
resource.setrlimit(resource.RLIMIT_CPU, (15, 15))
resource.setrlimit(resource.RLIMIT_AS, (768 * 1024**2, 768 * 1024**2))
Image.MAX_IMAGE_PIXELS = 25_000_000
warnings.simplefilter('error', Image.DecompressionBombWarning)
# Stable exit codes for EquipmentMedia::Photos. Never emit filenames or image data.
try:
    with Image.open(sys.argv[1], formats=['JPEG', 'PNG']) as source:
        if source.width * source.height > Image.MAX_IMAGE_PIXELS:
            sys.exit(10)
        if getattr(source, 'n_frames', 1) != 1:
            sys.exit(11)
        source.load()
        oriented = ImageOps.exif_transpose(source).convert('RGB')
        oriented.thumbnail((2400, 2400))
        clean = Image.new('RGB', oriented.size)
        clean.paste(oriented)
except (Image.DecompressionBombWarning, Image.DecompressionBombError):
    sys.exit(10)
except MemoryError:
    sys.exit(12)
except (OSError, ValueError, SyntaxError):
    sys.exit(13)

try:
    clean.save(sys.argv[2], format='JPEG', quality=88, optimize=True)
except MemoryError:
    sys.exit(12)
except OSError:
    sys.exit(14)
