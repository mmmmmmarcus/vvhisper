// Replaces librime-octagram's gram_db.cc. Android stores the grammar model
// uncompressed inside the APK, so it is mapped in place instead of being copied
// to app storage, where it would take another 384 MB. Same format and lookup.
#include "gram_db.h"
#include "gram_asset.h"
#include <cstring>
#include <sys/mman.h>
#include <unistd.h>

static const char* model = nullptr;

bool attach_grammar(int fd, off64_t offset, size_t length) {
  if (model) return true;
  const off64_t page = sysconf(_SC_PAGESIZE);
  const off64_t start = offset / page * page;
  const size_t lead = static_cast<size_t>(offset - start);
  void* base = mmap64(nullptr, length + lead, PROT_READ, MAP_PRIVATE, fd, start);
  if (base == MAP_FAILED) return false;
  // Pages are clean and file-backed, so the system can drop them at any time.
  const char* data = static_cast<const char*>(base) + lead;
  using rime::grammar::Metadata;
  static const char format[] = "Rime::Grammar/";
  bool valid = length > sizeof(Metadata) && !std::memcmp(data, format, sizeof(format) - 1);
  if (valid) {
    auto metadata = reinterpret_cast<const Metadata*>(data);
    const char* array = metadata->double_array.get();
    valid = array > data && array < data + length &&
            metadata->double_array_size <= static_cast<size_t>(data + length - array) / sizeof(uint32_t);
  }
  if (!valid) {
    munmap(base, length + lead);
    return false;
  }
  model = data;
  return true;
}

namespace rime {

bool GramDb::Load() {
  if (!model) return false;
  metadata_ = reinterpret_cast<grammar::Metadata*>(const_cast<char*>(model));
  trie_->set_array(metadata_->double_array.get(), metadata_->double_array_size);
  return true;
}

// The keyboard only reads the model.
bool GramDb::Save() { return false; }
bool GramDb::Build(const vector<pair<string, double>>&) { return false; }

int GramDb::Lookup(const string& context, const string& word, Match results[kMaxResults]) {
  size_t node_pos = 0, key_pos = 0;
  trie_->traverse(context.c_str(), node_pos, key_pos);
  if (key_pos != context.length()) return 0;
  return trie_->commonPrefixSearch(word.c_str(), results, kMaxResults, 0, node_pos);
}

}  // namespace rime
