FROM python:3.10-slim

RUN apt-get update && apt-get install -y \
  git \
  ffmpeg \
  mtools \
  python3-tk \
  cmake \
  build-essential \
  libsndfile1-dev \
  wget \
  unzip \
  && rm -rf /var/lib/apt/lists/*

WORKDIR /app
RUN git clone https://github.com/sahlberg/gba2psp.git
RUN git clone https://github.com/sahlberg/pop-fe.git

RUN wget https://github.com/GrabowskiDev/TempGBA4PSP-Single-game/releases/download/v2.0/TempGBA-Single-Game-v2.zip && \
  unzip TempGBA-Single-Game-v2.zip -d gba2psp/ && \
  rm TempGBA-Single-Game-v2.zip

RUN git clone --recursive https://github.com/dcherednik/atracdenc.git && \
  cmake -S atracdenc/src -B atracdenc/build && \
  cmake --build atracdenc/build && \
  cp atracdenc/build/atracdenc /usr/local/bin/

RUN pip install --no-cache-dir Pillow requests pytubefix rarfile PyPDF2 pycryptodome opencv-contrib-python

RUN mkdir -p /app/pop-fe/atracdenc/src && \
  ln -s /usr/local/bin/atracdenc /app/pop-fe/atracdenc/src/atracdenc

CMD ["/bin/bash"]
