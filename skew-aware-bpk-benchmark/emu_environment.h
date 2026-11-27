/*
 *  Created on: May 13, 2019
 *  Author: Subhadeep
 */

#ifndef EMU_ENVIRONMENT_H_
#define EMU_ENVIRONMENT_H_

#include <iostream>
#include <vector>
#include "rocksdb/table.h"

using namespace std;


// Shard bits of every block cache that the benchmarks create: 0 means a single shard.
// -1 restores the RocksDB default, which picks up to 64 shards from the capacity (at
// least 512 KB per shard).
const int BLOCK_CACHE_NUM_SHARD_BITS = 0;

class EmuEnv
{
private:
  EmuEnv(); 
  static EmuEnv *instance;

public:
  static EmuEnv* getInstance();

// Options set through command line 
  double size_ratio;                // T | used to set op->max_bytes_for_level_multiplier
  int buffer_size_in_pages;         // P
  int entries_per_page;             // B
  int entry_size;                   // E
  size_t buffer_size;               // M = P*B*E ; in Bytes
  int file_to_memtable_size_ratio;  // f
  uint64_t file_size;               // F
  int verbosity;                    // V

  // adding new parameters with Guanting
  uint16_t compaction_pri;                // C | 1:kMinOverlappingRatio, 2:kByCompensatedSize, 3:kOldestLargestSeqFirst, 4:kOldestSmallestSeqFirst
  double bits_per_key;                    // b
  uint16_t experiment_runs;               // R
  bool clear_sys_page_cache;              // cc | clear system page cache before experiment
  bool destroy;                           // dd | destroy db before experiments
  bool use_direct_reads;                  // dr
  bool use_direct_io_for_flush_and_compaction; // dw
  bool low_pri;                           // lp. If true, this write request is of lower priority if compaction is behind.

  uint32_t level0_file_num_compaction_trigger;
  int num_levels;                               // Maximum number of levels that a tree may have [RDB_default: 7]

  // TableOptions
  bool no_block_cache;    // TBC
  int block_cache_capacity; 
  double block_cache_high_priority_ratio; 
  bool cache_index_and_filter_blocks;
  bool cache_index_and_filter_blocks_with_high_priority;      // Deprecated by no_block_cache

  bool pin_top_level_index_and_filter;                        // TBC
  bool no_pinning = false;          // no_pin | do not pin any index or filter block in the block cache
  double bcc_metadata_ratio = 0.0;  // bcc_meta_ratio | block cache = ratio x index and filter size of RocksDB after ingestion (0 => use --BCC)
  bool monkey_load_only = false;    // monkey_load_only | Monkey's bits-per-key come from the load phase only, levels added later get 0
  bool only_monkey = false;  // only_monkey | only run Monkey in a finished run, see --bcc_meta_bytes
  uint64_t bcc_metadata_bytes = 0;  // bcc_meta_bytes | metadata size that bcc_meta_ratio multiplies instead of the one of RocksDB (0 => measured)
  // layout_entries | load each level directly (key span experiment): entries of each level from the
  // first non-empty one down to the last one; empty => regular ingestion (see loadLevelLayout)
  std::vector<uint64_t> layout_entries;
  std::string sst_dump_path = "";  // sst_dump_path | sst_dump binary that measures the metadata size that bcc_meta_ratio multiplies (empty => table properties of the open database)

  // E&A paper additions (query_lat_exp)
  bool keep_load_cache = false;   // keep_load_cache | start the query phase with the block cache left by loading (default: empty every method's block cache first)
  bool keep_dbs = false;          // keep_dbs | keep each method's database after its run (default: destroy it, to save space)
  bool run_monkey_coverage = false; // monkey_coverage | also run Monkey weighted by the part of the key space each level covers
  bool run_partitioned = false;   // partitioned | also run RocksDB with partitioned index and filters (rocksdb-partitioned)
  bool skip_mnemosyne = false;    // skip_mnemosyne | do not run Mnemosyne and Mnemosyne+
  std::string warmup_wpath = "";  // warmup_qwp | lookups run by every method before the query phase (not measured)
  bool rebuild_filters = false;   // rebuild_filters | rewrite every level >= 1 in place before the query phase, so that every filter is rebuilt


  // Other DBOptions
  bool create_if_missing = true;
  bool ribbon_filter = false;
  bool no_compression = false;            // no_compression | store SST files uncompressed
  bool run_monkey = false;                // monkey | also run Monkey (bottom-up and top-down) in query_lat_exp
  bool allow_write_stall;
  bool level_compaction_dynamic_level_bytes = true;
  rocksdb::BitsPerKeyAllocationType bits_per_key_alloc_type = rocksdb::BitsPerKeyAllocationType::kDefaultBpkAlloc;
  rocksdb::PointReadsTrackMethod point_reads_track_method = rocksdb::PointReadsTrackMethod::kNoTrack;
  uint8_t track_point_read_number_window_size = 64;
  double poiont_read_learning_rate = 0.8;

  // database path 
  string path;
  // workload path
  string ingestion_wpath;
  string query_wpath;
  string wpath;
  
  bool show_progress;
  uint32_t eval_point_read_statistics_accuracy_interval;
  // throughput_collect_interval == 0 means not collecting throughput
  uint32_t throughput_collect_interval;

  bool measure_IOs;
  bool print_IOs_per_file;
  long total_IOs;
  bool clean_caches_for_experiments;
 
  // ElasticBF (Li et al., ATC'19) -- see ../ELASTICBF.md
  bool run_elasticbf = false;           // --ebf : also run ElasticBF
  double ebf_unit_bits_per_key = 0.0;   // --ebf_unit_bpk (0 => = bits_per_key)
  uint32_t ebf_num_units = 6;           // --ebf_units
  uint64_t ebf_segment_size = 4ull << 20; // --ebf_seg_size (bytes)
  uint64_t ebf_life_time = 10000;       // --ebf_lifetime (#Gets)
  bool ebf_sync_load = false;           // --ebf_sync_load
  bool ebf_no_inheritance = false;      // --ebf_no_inherit
  bool ebf_keep_block_cache = false;    // --ebf_keep_bcc : do not shrink cache
  uint32_t ebf_seg_meta_bytes = 0;     // --ebf_seg_meta_bytes : also shrink the cache by this much per segment, for the segment metadata kept in memory

  // SHaMBa (Mun et al., ADMS'22) -- see ../SHAMBA.md
  bool run_shamba = false;                // --shamba : also run SHaMBa
  uint32_t shamba_num_modules = 2;        // --shamba_modules
  string shamba_skipping = "P";           // --shamba_skip : none, P or F
  double shamba_util_threshold_1 = 0.01;  // --shamba_th1 (whole filter)
  double shamba_util_threshold_2 = 0.02;  // --shamba_th2 (modules after the first)

  bool print_sst_stat;              // ps | print sst stats
  bool dump_query_stats;
  string dump_query_stats_filename;
};

#endif /*EMU_ENVIRONMENT_H_*/

