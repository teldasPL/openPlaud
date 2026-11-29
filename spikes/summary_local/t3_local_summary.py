#!/usr/bin/env python3
"""
openPlaud — test T3b: lokalne podsumowanie po polsku (MLX, Mac z procesorem Apple M).

Co robi:
  1. Wczytuje transkrypcję z aplikacji testowej T2 (plik *_whisper.txt).
  2. Dla każdego modelu: dzieli tekst na części, streszcza każdą, potem łączy w jedno podsumowanie
     (map-reduce — ten sam schemat zadziała na iPhonie przy nagraniach 1–2 h).
  3. Zapisuje podsumowania i raport czasu w folderze wyniki/ obok skryptu.

Wszystko działa lokalnie. Z internetu pobierane są tylko modele (jednorazowo).

Uruchomienie:
  python3 -m pip install mlx-lm
  python3 t3_local_summary.py ~/Downloads/<plik>_whisper.txt
"""
import os
import re
import sys
import time

MODELS = [
    # (nazwa w raporcie, repozytorium na Hugging Face, przybliżony rozmiar)
    ("Bielik-Minitron-7B (PL)", "agentGreg/Bielik-Minitron-7B-v3.0-Instruct-MLX-4bit", "3,9 GB"),
    ("Qwen3-4B-Instruct", "mlx-community/Qwen3-4B-Instruct-2507-4bit", "2,3 GB"),
    ("Gemma-3-4B", "mlx-community/gemma-3-4b-it-4bit", "2,6 GB"),
]

CHUNK_CHARS = 6000  # ok. 8–10 min rozmowy; mieści się w pamięci iPhone'a

MAP_PROMPT = """Poniżej fragment transkrypcji spotkania firmowego (część {i} z {n}). Transkrypcja pochodzi z automatycznego rozpoznawania mowy i zawiera błędy.

Wypisz po polsku, w punktach:
- omawiane tematy,
- decyzje,
- kwoty, liczby i terminy (dokładnie tak, jak padły),
- zadania (kto, co, do kiedy — jeśli padło),
- osoby, firmy i produkty.
Zachowaj znaczniki czasu [g:mm:ss] przy najważniejszych punktach. Nie wymyślaj niczego, czego nie ma w tekście.

FRAGMENT:
{text}"""

REDUCE_PROMPT = """Poniżej notatki z kolejnych części jednego spotkania firmowego. Napisz po polsku jedno podsumowanie spotkania w Markdown:

1. „W skrócie” — 2–3 zdania.
2. Sekcje tematyczne (## nagłówek) z punktami: decyzje, kwoty, terminy, ustalenia. Przy punktach zostaw znaczniki czasu.
3. „Zadania” — lista: osoba (jeśli znana), zadanie, termin.

Nie wymyślaj faktów. Jeśli coś jest niejasne, napisz to wprost.

NOTATKI:
{notes}"""


def load_transcript(path: str) -> str:
    text = open(path, encoding="utf-8").read()
    if "TRANSKRYPCJA" in text:
        text = text.split("TRANSKRYPCJA", 1)[1]
    lines = [l for l in text.splitlines() if re.sub(r"^\[[\d:]+\]\s*", "", l).strip()]
    return "\n".join(lines).strip()


def chunks(text: str, size: int):
    out, cur = [], []
    for line in text.splitlines():
        if sum(len(l) for l in cur) + len(line) > size and cur:
            out.append("\n".join(cur))
            cur = []
        cur.append(line)
    if cur:
        out.append("\n".join(cur))
    return out


def run_model(label: str, repo: str, transcript: str, outdir: str) -> str:
    from mlx_lm import generate, load
    try:
        from mlx_lm.sample_utils import make_sampler
        sampler = make_sampler(temp=0.3)
    except Exception:
        sampler = None

    print(f"\n=== {label} ({repo})")
    t0 = time.time()
    model, tok = load(repo)
    t_load = time.time() - t0

    def ask(prompt: str, max_tokens: int) -> tuple[str, int]:
        msgs = [{"role": "user", "content": prompt}]
        p = tok.apply_chat_template(msgs, add_generation_prompt=True, tokenize=False)
        kw = {"max_tokens": max_tokens, "verbose": False}
        if sampler is not None:
            kw["sampler"] = sampler
        out = generate(model, tok, prompt=p, **kw)
        return out.strip(), len(tok.encode(out))

    parts = chunks(transcript, CHUNK_CHARS)
    notes, gen_tokens = [], 0
    t1 = time.time()
    for i, part in enumerate(parts, 1):
        print(f"  część {i}/{len(parts)}…", flush=True)
        note, n = ask(MAP_PROMPT.format(i=i, n=len(parts), text=part), 700)
        notes.append(f"### Część {i}\n{note}")
        gen_tokens += n
    print("  łączenie…", flush=True)
    summary, n = ask(REDUCE_PROMPT.format(notes="\n\n".join(notes)), 1500)
    gen_tokens += n
    t_gen = time.time() - t1

    safe = re.sub(r"[^A-Za-z0-9]+", "_", label).strip("_")
    with open(os.path.join(outdir, f"T3_{safe}.md"), "w", encoding="utf-8") as f:
        f.write(f"# {label}\n\n{summary}\n\n---\n\n## Notatki z części\n\n" + "\n\n".join(notes))
    line = f"{label}: ładowanie {t_load:.0f} s, podsumowanie {t_gen / 60:.1f} min, {len(parts)} części, ok. {gen_tokens / max(t_gen, 1):.0f} tok/s"
    print("  " + line)
    del model
    return line


def main():
    if len(sys.argv) < 2:
        sys.exit("Podaj ścieżkę do pliku *_whisper.txt, np.: python3 t3_local_summary.py ~/Downloads/plik_whisper.txt")
    transcript = load_transcript(os.path.expanduser(sys.argv[1]))
    outdir = os.path.join(os.path.dirname(os.path.abspath(__file__)), "wyniki")
    os.makedirs(outdir, exist_ok=True)
    only = os.environ.get("MODEL")  # np. MODEL=Bielik uruchamia tylko jeden model

    report = [f"Transkrypcja: {len(transcript)} znaków"]
    for label, repo, size in MODELS:
        if only and only.lower() not in label.lower():
            continue
        try:
            report.append(run_model(label, repo, transcript, outdir))
        except Exception as e:  # jeden model nie blokuje reszty
            report.append(f"{label}: BŁĄD — {type(e).__name__}: {e}")
            print("  " + report[-1])

    with open(os.path.join(outdir, "T3_raport.txt"), "w", encoding="utf-8") as f:
        f.write("\n".join(report))
    print("\nRAPORT T3b\n" + "\n".join(report))
    print(f"\nPodsumowania zapisane w: {outdir}")


if __name__ == "__main__":
    main()
