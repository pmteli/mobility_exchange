ARG RAILS_IMAGE=freedme-rails-demo:latest
FROM ${RAILS_IMAGE}
USER root
RUN apt-get update && apt-get install -y --no-install-recommends python3-venv && rm -rf /var/lib/apt/lists/* \
 && python3 -m venv /opt/background \
 && /opt/background/bin/pip install --no-cache-dir 'onnxruntime==1.23.2' 'numpy==2.2.6' 'Pillow==11.3.0'
ENV U2NET_HOME=/opt/models OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 BACKGROUND_REMOVAL_PYTHON=/opt/background/bin/python
RUN mkdir -p /opt/models && curl -fL --retry 2 --max-time 120 https://github.com/danielgatis/rembg/releases/download/v0.0.0/u2netp.onnx -o /opt/models/u2netp.onnx \
 && echo "8e83ca70e441ab06c318d82300c84806  /opt/models/u2netp.onnx" | md5sum -c -
COPY script/remove_equipment_background.py /app/script/remove_equipment_background.py
USER rails
CMD ["bin/rails", "runner", "script/photo_background_worker.rb"]
