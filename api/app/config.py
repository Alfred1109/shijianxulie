from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file='.env', env_file_encoding='utf-8', extra='ignore')

    app_name: str = 'Medical Semantic Layer API'
    app_env: str = 'dev'
    db_dsn: str = 'sqlite:///../data/medical_semantic.sqlite'
    db_pool_min_size: int = 1
    db_pool_max_size: int = 10


settings = Settings()
