# CarveKit's own web API polls with a fixed 5s sleep; this serves the same pipeline directly.
import io
import threading

from carvekit.web.schemas.config import MLConfig
from carvekit.web.utils.init_utils import init_interface
from fastapi import FastAPI, Request, Response
from PIL import Image, UnidentifiedImageError
from starlette.concurrency import run_in_threadpool

# Matches Replicate's lucataco/remove-bg: tracer_b7 segmentation + FBA matting.
interface = init_interface(
    MLConfig(
        segmentation_network="tracer_b7",
        preprocessing_method="none",
        postprocessing_method="fba",
        seg_mask_size=640,
        trimap_dilation=30,
        trimap_erosion=5,
        device="cuda",
    )
)
gpu = threading.Lock()
app = FastAPI()


def process(data: bytes) -> bytes:
    image = Image.open(io.BytesIO(data)).convert("RGB")
    with gpu:
        result = interface([image])[0]
    out = io.BytesIO()
    result.save(out, format="PNG")
    return out.getvalue()


@app.post("/remove")
async def remove(request: Request):
    try:
        png = await run_in_threadpool(process, await request.body())
    except UnidentifiedImageError:
        return Response("not an image", status_code=400)
    return Response(png, media_type="image/png")
