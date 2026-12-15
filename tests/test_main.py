from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)


def test_root_endpoint():
    response = client.get("/")

    assert response.status_code == 200
    assert response.json()["application"] == "FastAPI Secure CI/CD"


def test_health_endpoint():
    response = client.get("/health")

    assert response.status_code == 200
    assert response.json() == {"status": "healthy"}


def test_unknown_endpoint():
    response = client.get("/unknown")

    assert response.status_code == 404


def test_method_not_allowed():
    response = client.post("/health")

    assert response.status_code == 405
