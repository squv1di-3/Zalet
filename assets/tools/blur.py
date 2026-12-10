"""Пошук і розмиття облич та номерів авто. Усе локально, без мережі.

blur.py detect <відео> <tracks.json> <ключ>
blur.py apply  <відео> <tracks.json> <вихід.mp4> <ffmpeg> [id,id,...]
"""

import json
import os
import subprocess
import sys

import cv2
import numpy as np

STEP = 3  # шукаємо в кожному третьому кадрі
SCALE = 0.5  # на зменшеному кадрі швидше


def cascade(name):
    found = cv2.CascadeClassifier(os.path.join(cv2.data.haarcascades, name))
    if found.empty():
        raise SystemExit('Не завантажився детектор ' + name)
    return found


def overlap(a, b):
    left, top = max(a[0], b[0]), max(a[1], b[1])
    right = min(a[0] + a[2], b[0] + b[2])
    bottom = min(a[1] + a[3], b[1] + b[3])
    inter = max(0, right - left) * max(0, bottom - top)
    union = a[2] * a[3] + b[2] * b[3] - inter
    return inter / union if union else 0


def find(gray, detectors):
    """[(вид, [x, y, w, h])] у координатах повного кадру, без дублів."""
    front, profile, plate = detectors
    width = gray.shape[1]
    found = []

    def add(kind, boxes, mirrored=False):
        for x, y, w, h in boxes:
            if mirrored:
                x = width - x - w
            box = [int(x / SCALE), int(y / SCALE), int(w / SCALE), int(h / SCALE)]
            if all(k != kind or overlap(box, other) < 0.3 for k, other in found):
                found.append((kind, box))

    add('face', front.detectMultiScale(gray, 1.1, 6, minSize=(36, 36)))
    add('face', profile.detectMultiScale(gray, 1.1, 6, minSize=(36, 36)))
    add('face', profile.detectMultiScale(cv2.flip(gray, 1), 1.1, 6, minSize=(36, 36)), True)
    add('plate', plate.detectMultiScale(gray, 1.1, 5, minSize=(40, 14)))
    return found


def detect(video, out, key):
    detectors = (
        cascade('haarcascade_frontalface_default.xml'),
        cascade('haarcascade_profileface.xml'),
        cascade('haarcascade_russian_plate_number.xml'),
    )
    cap = cv2.VideoCapture(video)
    if not cap.isOpened():
        raise SystemExit('Не вдалося відкрити відео')
    fps = cap.get(cv2.CAP_PROP_FPS) or 30
    total = int(cap.get(cv2.CAP_PROP_FRAME_COUNT)) or 1
    tracks, thumbs, frame, shown = [], {}, 0, -1
    folder = os.path.dirname(out)
    os.makedirs(folder, exist_ok=True)

    while True:
        ok = cap.grab()
        if not ok:
            break
        if frame % STEP == 0:
            ok, image = cap.retrieve()
            if not ok:
                break
            small = cv2.resize(image, None, fx=SCALE, fy=SCALE)
            gray = cv2.equalizeHist(cv2.cvtColor(small, cv2.COLOR_BGR2GRAY))
            used = set()
            for kind, box in find(gray, detectors):
                # Продовжуємо слід, який був тут не більш ніж секунду тому.
                best, score = None, 0.15
                for i, t in enumerate(tracks):
                    last = t['boxes'][-1]
                    if i in used or t['kind'] != kind or frame - last[0] > fps:
                        continue
                    s = overlap(box, last[1:])
                    if s > score:
                        best, score = i, s
                if best is None:
                    best = len(tracks)
                    tracks.append({'id': best, 'kind': kind, 'boxes': []})
                used.add(best)
                tracks[best]['boxes'].append([frame] + box)
                area = box[2] * box[3]
                if area > thumbs.get(best, (0, None))[0]:
                    x, y, w, h = box
                    crop = image[max(0, y):y + h, max(0, x):x + w]
                    if crop.size:
                        thumbs[best] = (area, cv2.resize(crop, (96, max(1, 96 * h // w))))
            percent = min(100, frame * 100 // total)
            if percent != shown:
                shown = percent
                print('progress=%d' % percent, flush=True)
        frame += 1
    cap.release()

    result = []
    for t in tracks:
        # Поодинокий збіг — майже завжди помилка детектора.
        if len(t['boxes']) < 3:
            continue
        thumb = os.path.join(folder, 'thumb_%d.png' % t['id'])
        if t['id'] in thumbs:
            cv2.imencode('.png', thumbs[t['id']][1])[1].tofile(thumb)
        t['from_ms'] = int(t['boxes'][0][0] * 1000 / fps)
        t['to_ms'] = int((t['boxes'][-1][0] + STEP) * 1000 / fps)
        t['thumb'] = thumb
        result.append(t)
    with open(out + '.part', 'w', encoding='utf-8') as file:
        json.dump({'key': key, 'tracks': result}, file, ensure_ascii=False)
    os.replace(out + '.part', out)


def box_at(boxes, frame):
    """Прямокутник сліду в кадрі: між знахідками — рівний перехід."""
    if frame < boxes[0][0] - STEP * 2 or frame > boxes[-1][0] + STEP * 2:
        return None
    if frame <= boxes[0][0]:
        return boxes[0][1:]
    for a, b in zip(boxes, boxes[1:]):
        if a[0] <= frame <= b[0]:
            k = (frame - a[0]) / (b[0] - a[0])
            return [a[i] + (b[i] - a[i]) * k for i in range(1, 5)]
    return boxes[-1][1:]


def blur_box(image, box, kind):
    height, width = image.shape[:2]
    x, y, w, h = box
    # Із запасом: волосся, підборіддя, рамка номера.
    x0, y0 = max(0, int(x - w * 0.15)), max(0, int(y - h * 0.2))
    x1, y1 = min(width, int(x + w * 1.15)), min(height, int(y + h * 1.2))
    if x1 - x0 < 2 or y1 - y0 < 2:
        return
    region = image[y0:y1, x0:x1]
    rw, rh = x1 - x0, y1 - y0
    # Усереднення в кілька клітинок: риси не відновити; розмиття згладжує краї клітинок.
    tiny = cv2.resize(region, (5, max(2, 5 * rh // rw)), interpolation=cv2.INTER_AREA)
    soft = cv2.GaussianBlur(
        cv2.resize(tiny, (rw, rh), interpolation=cv2.INTER_LINEAR), (0, 0), max(6, rw / 12))
    if kind == 'face':
        mask = np.zeros((rh, rw), np.uint8)
        cv2.ellipse(mask, (rw // 2, rh // 2), (rw // 2, rh // 2), 0, 0, 360, 255, -1)
        region[mask > 0] = soft[mask > 0]
    else:
        region[:] = soft


def apply(video, tracks_file, out, ffmpeg, ids):
    with open(tracks_file, encoding='utf-8') as file:
        tracks = [t for t in json.load(file)['tracks'] if t['id'] in ids]
    cap = cv2.VideoCapture(video)
    if not cap.isOpened():
        raise SystemExit('Не вдалося відкрити відео')
    fps = cap.get(cv2.CAP_PROP_FPS) or 30
    width = int(cap.get(cv2.CAP_PROP_FRAME_WIDTH))
    height = int(cap.get(cv2.CAP_PROP_FRAME_HEIGHT))
    total = int(cap.get(cv2.CAP_PROP_FRAME_COUNT)) or 1
    encoder = subprocess.Popen(
        [ffmpeg, '-hide_banner', '-loglevel', 'error', '-y',
         '-f', 'rawvideo', '-pix_fmt', 'bgr24', '-s', '%dx%d' % (width, height),
         '-r', '%g' % fps, '-i', '-', '-i', video,
         '-map', '0:v', '-map', '1:a?',
         '-c:v', 'libx264', '-preset', 'fast', '-crf', '18',
         '-profile:v', 'high', '-pix_fmt', 'yuv420p',
         '-c:a', 'copy', '-movflags', '+faststart', '-f', 'mp4', out],
        stdin=subprocess.PIPE,
    )
    frame, shown = 0, -1
    try:
        while True:
            ok, image = cap.read()
            if not ok:
                break
            for t in tracks:
                box = box_at(t['boxes'], frame)
                if box is not None:
                    blur_box(image, box, t['kind'])
            encoder.stdin.write(image.tobytes())
            percent = min(100, frame * 100 // total)
            if percent != shown:
                shown = percent
                print('progress=%d' % percent, flush=True)
            frame += 1
        encoder.stdin.close()
        if encoder.wait() != 0:
            raise SystemExit('ffmpeg не зміг записати відео з розмиттям')
    finally:
        cap.release()
        if encoder.poll() is None:
            encoder.kill()


if __name__ == '__main__':
    if sys.argv[1] == 'detect':
        detect(sys.argv[2], sys.argv[3], sys.argv[4])
    else:
        chosen = sys.argv[6] if len(sys.argv) > 6 else ''
        apply(sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5],
              {int(i) for i in chosen.split(',') if i})
