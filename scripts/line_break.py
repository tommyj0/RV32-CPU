import argparse

def align_rom(file_name, align_bytes=4, depth=None):
  with open(file_name, "r") as file:
    master_line = "".join(file.readlines()).replace("\n", "").replace("\r", "")

  align_chars = align_bytes * 2 # each hex char is half a byte
  if len(master_line) % align_chars != 0:
    raise Exception(f"incorrect line length for {align_bytes} byte alignment\n line: {master_line}")

  word_count = len(master_line) // align_chars
  if depth is not None and word_count > depth:
    raise ValueError(f"ROM image has {word_count} words, exceeding configured depth of {depth}")

  with open(file_name, "w") as file:
    for i in range(word_count):
      for j in range(4):
        start_index = 8 * i + 6 - j * 2
        file.write(f"{master_line[start_index:start_index + 2]}")
      file.write("\n")
    if depth is not None:
      file.write("00000000\n" * (depth - word_count))
    
    
if __name__ == "__main__":
  parser = argparse.ArgumentParser()
  parser.add_argument("--depth", type=int, help="zero-extend the ROM image to this word depth")
  parser.add_argument("file_name")
  args = parser.parse_args()
  align_rom(args.file_name, depth=args.depth)
