from contextlib import asynccontextmanager
from pathlib import Path

from fastapi import FastAPI
from fastapi.responses import FileResponse, RedirectResponse, Response
from fastapi.staticfiles import StaticFiles

from app.config import settings
from app.db.session import close_pool, start_pool
from app.routers import features, ops, patients, terminology, usecases


@asynccontextmanager
async def lifespan(_: FastAPI):
    start_pool()
    try:
        yield
    finally:
        close_pool()


app = FastAPI(title=settings.app_name, lifespan=lifespan)
ui_dir = Path(__file__).resolve().parent / 'ui'

app.mount('/dashboard-assets', StaticFiles(directory=ui_dir), name='dashboard-assets')

app.include_router(terminology.router)
app.include_router(patients.router)
app.include_router(features.router)
app.include_router(ops.router)
app.include_router(usecases.router)


@app.get('/healthz')
def healthz() -> dict[str, str]:
    return {'status': 'ok', 'env': settings.app_env}


@app.get('/')
def root() -> RedirectResponse:
    return RedirectResponse(url='/dashboard/diabetes', status_code=307)


@app.get('/favicon.ico')
def favicon() -> Response:
    return Response(status_code=204)


@app.get('/dashboard/diabetes')
def diabetes_dashboard() -> FileResponse:
    return FileResponse(ui_dir / 'index.html')
