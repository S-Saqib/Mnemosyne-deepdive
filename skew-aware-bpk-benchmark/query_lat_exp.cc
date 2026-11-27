// Copyright (c) 2011-present, Facebook, Inc.  All rights reserved.
//  This source code is licensed under both the GPLv2 (found in the
//  COPYING file in the root directory) and Apache 2.0 License
//  (found in the LICENSE.Apache file in the root directory).

#include <math.h>
#include <limits.h>
#include <atomic>
#include <mutex>
//#include <thread>
#include <unordered_map>
#include <unordered_set>
#include <queue>
#include <iomanip>
#include <sstream>
#include "rocksdb/env.h"
#include "rocksdb/iostats_context.h"
#include "rocksdb/perf_context.h"
#include "rocksdb/statistics.h"
#include "rocksdb/trace_reader_writer.h"
#include "rocksdb/elastic_bf.h"
#include "args.hxx"
#include "aux_time.h"
#include "emu_environment.h"
#include "workload_stats.h"
#include "emu_util.h"


using namespace rocksdb;

// Specify your path of workload file here
std::string ingestion_workloadPath = "./workload.txt";
std::string query_workloadPath = "./workload.txt";
std::string kDBPath = "./db_working_home";
std::string query_statsPath = "./dump_query_stats.txt";
QueryTracker global_query_tracker;
QueryTracker global_monkey_bottom_up_query_tracker;
QueryTracker global_monkey_top_down_query_tracker;
QueryTracker global_monkey_coverage_query_tracker;
QueryTracker global_partitioned_query_tracker;
QueryTracker global_mnemosyne_query_tracker;
QueryTracker global_mnemosyne_plus_query_tracker;
QueryTracker global_elasticbf_query_tracker;
QueryTracker global_shamba_query_tracker;



DB* db = nullptr;
DB* db_monkey = nullptr;
DB* db_mnemosyne = nullptr;
DB* db_mnemosyne_plus = nullptr;
DB* db_elasticbf = nullptr;
DB* db_shamba = nullptr;
ofstream running_stats_of;

int T_DEFAULT = 2;
int BUFFER_SIZE_IN_PAGES_DEFAULT = 128;
int ENTRIES_PER_PAGE_DEFAULT = 128;
int ENTRY_SIZE_DEFAULT = 128;
int FILE_TO_MEMTABLE_SIZE_RATIO_DEFAULT = 1;
int VERBOSITY_DEFAULT = 0;
int COMPACTION_PRI_DEFAULT = 1;
int L0_FILE_NUM_COMPACTION_TRIGGER_DEFAULT = 4;
int BLOCK_CACHE_CAPACITY_DEFAULT = 8*1024;
double BLOCK_CACHE_HIGH_PRIORITY_RATIO_DEFAULT = 0.5;
double FILTER_BPK_DEFAULT = 10.0;
int NUMBER_OF_RUNS_DEFAULT = 1;
int LSM_NUM_LEVELS_DEFAULT = 7;


int runExperiments(EmuEnv* _env);    // API
int parse_arguments2(int argc, char *argv[], EmuEnv* _env);

int main(int argc, char *argv[]) {
  // check emu_environment.h for the contents of EmuEnv and also the definitions of the singleton experimental environment 
  EmuEnv* _env = EmuEnv::getInstance();
  // parse the command line arguments
  if (parse_arguments2(argc, argv, _env)) {
    exit(1);
  }
    
  my_clock start_time, end_time;
  running_stats_of << "Starting experiments ..."<<std::endl;
  if (my_clock_get_time(&start_time) == -1) {
    std::cerr << "Failed to get experiment start time" << std::endl;
  }
  // Run the experiments
  int s = runExperiments(_env); 
  if (my_clock_get_time(&end_time) == -1) {
    std::cerr << "Failed to get experiment end time" << std::endl;
  }
  double experiment_exec_time = getclock_diff_ns(start_time, end_time);

  running_stats_of << std::endl << std::fixed << std::setprecision(2) 
            << "===== End of all experiments in "
            << experiment_exec_time/1000000 << "ms !! ===== "<< std::endl;
  
  // show average results for the number of experiment runs
  printEmulationOutput(_env, &global_query_tracker, running_stats_of, _env->experiment_runs);
  running_stats_of << "==========================================================" << std::endl;
  if (_env->run_monkey) {
    printEmulationOutput(_env, &global_monkey_bottom_up_query_tracker, running_stats_of, _env->experiment_runs);
    running_stats_of << "==========================================================" << std::endl;
    printEmulationOutput(_env, &global_monkey_top_down_query_tracker, running_stats_of, _env->experiment_runs);
    running_stats_of << "==========================================================" << std::endl;
  }
  printEmulationOutput(_env, &global_mnemosyne_query_tracker, running_stats_of, _env->experiment_runs);
  running_stats_of << "==========================================================" << std::endl;
  printEmulationOutput(_env, &global_mnemosyne_plus_query_tracker, running_stats_of, _env->experiment_runs);
  if (_env->run_elasticbf) {
    running_stats_of << "==========================================================" << std::endl;
    printEmulationOutput(_env, &global_elasticbf_query_tracker, running_stats_of, _env->experiment_runs);
  }
  if (_env->run_shamba) {
    running_stats_of << "==========================================================" << std::endl;
    printEmulationOutput(_env, &global_shamba_query_tracker, running_stats_of, _env->experiment_runs);
  }
  
  running_stats_of << "===== Average stats of " << _env->experiment_runs << " runs ====="  << std::endl;


  return 0;
}

// Run rocksdb experiments for experiment_runs
// 1.Initiate experiments environment and rocksDB options
// 2.Preload workload into memory
// 3.Run workload and collect stas for each run
int runExperiments(EmuEnv* _env) {
 
  Options options;
  WriteOptions write_options;
  ReadOptions read_options;
  BlockBasedTableOptions table_options;
  FlushOptions flush_options;
 
  WorkloadDescriptor ingestion_wd(_env->ingestion_wpath);
  WorkloadDescriptor query_wd(_env->query_wpath);
 
  //WorkloadDescriptor wd(workloadPath);
  // init RocksDB configurations and experiment settings
  configOptions(_env, &options, &table_options, &write_options, &read_options, &flush_options);
   EnvOptions env_options (options);
  if (!_env->layout_entries.empty()) {
    // key span experiment: the levels are loaded directly (loadLevelLayout) and must
    // stay as loaded; the workload is read-only, so no compaction is skipped
    options.disable_auto_compactions = true;
  }
  // parsing workload, already saved in some files, into memory for later use
  loadWorkload(&ingestion_wd);
  loadWorkload(&query_wd);
  // lookups that every method runs before its query phase (--warmup_qwp), not measured
  WorkloadDescriptor warmup_wd(_env->warmup_wpath.empty() ? _env->query_wpath : _env->warmup_wpath);
  if (!_env->warmup_wpath.empty()) loadWorkload(&warmup_wd);
      
  uint64_t bloom_false_positives;
  
  // Starting experiments
  assert(_env->experiment_runs >= 1);
  for (int i = 0; i < _env->experiment_runs; ++i) {
    // Reopen DB
    if (_env->destroy) {
      Status destroy_status = DestroyDB(_env->path, options);
      if (!destroy_status.ok()) running_stats_of << destroy_status.ToString() << std::endl;
      destroy_status = DestroyDB(_env->path + "-monkey-bottom-up", options);
      if (!destroy_status.ok()) running_stats_of << destroy_status.ToString() << std::endl;
      destroy_status = DestroyDB(_env->path + "-monkey-top-down", options);
      if (!destroy_status.ok()) running_stats_of << destroy_status.ToString() << std::endl;
      destroy_status = DestroyDB(_env->path + "-mnemosyne", options);
      if (!destroy_status.ok()) running_stats_of << destroy_status.ToString() << std::endl;
      destroy_status = DestroyDB(_env->path + "-mnemosyne-plus", options);
      if (!destroy_status.ok()) running_stats_of << destroy_status.ToString() << std::endl;
      if (_env->run_elasticbf) {
        destroy_status = DestroyDB(_env->path + "-elasticbf", options);
        if (!destroy_status.ok()) running_stats_of << destroy_status.ToString() << std::endl;
      }
      if (_env->run_shamba) {
        destroy_status = DestroyDB(_env->path + "-shamba", options);
        if (!destroy_status.ok()) running_stats_of << destroy_status.ToString() << std::endl;
      }
    }
    Status s;
    // Prepare Perf and I/O stats   
    QueryTracker *ingestion_query_track = new QueryTracker();   // stats tracker for each run
    options.statistics = ROCKSDB_NAMESPACE::CreateDBStatistics();

    // Run by every method right before its query phase (and before its counters are
    // reset): the warm-up lookups (--warmup_qwp), the rebuild of every filter
    // (--rebuild_filters), and, unless --keep_load_cache, an empty block cache, so that
    // every method starts the query phase from the same cache state.
    auto prepare_query_phase = [&](DB*& pdb, Options& popt, BlockBasedTableOptions& ptopt, const std::string& pname) {
      if (!_env->warmup_wpath.empty()) {
        QueryTracker *warmup_track = new QueryTracker();
        std::cout << "Warm-up lookups with " << pname << "..." << std::endl;
        runWorkload(pdb, _env, &popt, &ptopt, &write_options, &read_options, &flush_options, &env_options, &warmup_wd, warmup_track, running_stats_of);
        running_stats_of << "warm-up (" << pname << "): " << warmup_track->total_completed << " operations" << std::endl;
        delete warmup_track;
      }
      if (_env->rebuild_filters) {
        Status rs = rewriteLevelsInPlace(pdb, popt, running_stats_of, pname);
        if (!rs.ok()) {
          std::cerr << "rebuild of the filters of " << pname << " failed: " << rs.ToString() << std::endl;
          exit(1);
        }
        printLevelBitsPerKey(pdb, pname + " after rebuild", running_stats_of);
      }
      printCacheContent(pdb, pname, running_stats_of, "cache at query start");
      if (!_env->keep_load_cache) {
        const BlockBasedTableOptions* t = pdb->GetOptions().table_factory->GetOptions<BlockBasedTableOptions>();
        if (t && t->block_cache) t->block_cache->EraseUnRefEntries();
        printCacheContent(pdb, pname, running_stats_of, "cache after emptying");
      }
    };
    // each method's database is destroyed after its run unless --keep_dbs
    auto drop_db = [&](const std::string& dbpath) {
      if (_env->keep_dbs) return;
      Status ds = DestroyDB(dbpath, options);
      if (!ds.ok()) running_stats_of << "destroy " << dbpath << ": " << ds.ToString() << std::endl;
    };

    // RocksDB with partitioned index and filters (--partitioned): RocksDB's own way to
    // keep only a small top-level index per file in memory (pinned), the partitions
    // being cached like the other blocks
    auto run_partitioned = [&]() {
      if (!_env->run_partitioned) return;
      const std::string name = "rocksdb-partitioned";
      Options popt = options;
      BlockBasedTableOptions ptopt = table_options;
      ptopt.index_type = BlockBasedTableOptions::IndexType::kTwoLevelIndexSearch;
      ptopt.partition_filters = true;
      ptopt.metadata_block_size = 4096;
      ptopt.pin_top_level_index_and_filter = true;
      ptopt.cache_index_and_filter_blocks_with_high_priority = true;
      if (_env->block_cache_capacity != 0) {
        ptopt.block_cache = NewLRUCache((uint64_t)_env->block_cache_capacity*1024, BLOCK_CACHE_NUM_SHARD_BITS, false, _env->block_cache_high_priority_ratio);
      }
      popt.create_if_missing = true;
      popt.table_factory.reset(NewBlockBasedTableFactory(ptopt));
      popt.statistics = ROCKSDB_NAMESPACE::CreateDBStatistics();
      DB* pdb = nullptr;
      Status ps = DB::Open(popt, _env->path + "-" + name, &pdb);
      if (!ps.ok()) { std::cerr << ps.ToString() << std::endl; exit(1); }
      QueryTracker *ingest_track = new QueryTracker();
      std::cout << "Ingesting workload (purely inserts) with " << name << "..." << std::endl;
      ingestWorkload(pdb, _env, &popt, &ptopt, &write_options, &read_options, &flush_options, &env_options, &ingestion_wd, ingest_track, running_stats_of);
      if (!_env->layout_entries.empty()) printLevelSpans(pdb, name, running_stats_of);
      delete ingest_track;
      ps = ReopenDB(pdb, popt, flush_options);
      prepare_query_phase(pdb, popt, ptopt, name);
      get_iostats_context()->Reset();
      get_perf_context()->Reset();
      get_perf_context()->ClearPerLevelPerfContext();
      get_perf_context()->EnablePerLevelPerfContext();
      SetPerfLevel(rocksdb::PerfLevel::kEnableTime);
      pdb->GetOptions().statistics->Reset();
      QueryTracker *ptrack = new QueryTracker();
      std::cout << "Executing workload (containing mixed operations) with " << name << "..." << std::endl;
      runWorkload(pdb, _env, &popt, &ptopt, &write_options, &read_options, &flush_options, &env_options, &query_wd, ptrack, running_stats_of);
      SetPerfLevel(kDisable);
      populateQueryTracker(ptrack, pdb, ptopt, _env, running_stats_of);
      dumpStats(&global_partitioned_query_tracker, ptrack);
      const uint64_t pfp = ptrack->bloom_sst_hit_count - ptrack->bloom_sst_true_positive_count;
      running_stats_of << "accessed data blocks (" << name << "): " << ptrack->data_block_read_count << std::endl;
      running_stats_of << "read bytes (" << name << "): " << ptrack->bytes_read << std::endl;
      running_stats_of << "overall false positives (" << name << "): " << pfp << std::endl;
      printMissStats(pdb, name, ptrack, 0, running_stats_of);
      if (ptrack->point_lookups_completed + ptrack->zero_point_lookups_completed > 0) {
        running_stats_of << std::fixed << std::setprecision(6) << "point query latency (" << name << "): " << static_cast<double>(ptrack->point_lookups_cost +
          ptrack->zero_point_lookups_cost)/(ptrack->point_lookups_completed + ptrack->zero_point_lookups_completed)/1000000 << " (ms/query)" << std::endl;
      }
      delete ptrack;
      get_perf_context()->ClearPerLevelPerfContext();
      CloseDB(pdb, flush_options);
      drop_db(_env->path + "-" + name);
    };

    auto run_monkey = [&]() {
    if (_env->run_monkey) {
      // Monkey derives the bits-per-key of each level from the expected number of entries (same estimation as runtime_tput_exp)
      long num_inserts = ingestion_wd.insert_num + query_wd.insert_num;
      long space_amp = std::min((long)query_wd.update_num, (long)(num_inserts*(1.0 - 1.0/_env->size_ratio)));
      if (_env->monkey_load_only) {
        num_inserts = ingestion_wd.insert_num;
        space_amp = 0;
      }
      // bottom-up fills the tree from the last level (dynamic level bytes), top-down fills it from level 1
      // with --layout_entries the levels are known exactly, so bottom-up and top-down are
      // the same Monkey: it runs once, as "monkey"
      const bool layout = !_env->layout_entries.empty();
      // (bottom-up, coverage-aware): Monkey-BU and Monkey-TD, or Monkey alone with a layout,
      // and the coverage-aware Monkey (bottom-up) with --monkey_coverage
      std::vector<std::pair<bool, bool>> variants = layout ? std::vector<std::pair<bool, bool>>{{true, false}}
          : std::vector<std::pair<bool, bool>>{{true, false}, {false, false}};
      if (_env->run_monkey_coverage) variants.push_back({true, true});
      for (const auto& variant : variants) {
        const bool bottom_up = variant.first;
        const bool coverage = variant.second;
        std::string name = coverage ? "monkey-coverage" : (layout ? "monkey" : (bottom_up ? "monkey-bottom-up" : "monkey-top-down"));
        QueryTracker *global_monkey_query_tracker = coverage ? &global_monkey_coverage_query_tracker :
            (bottom_up ? &global_monkey_bottom_up_query_tracker : &global_monkey_top_down_query_tracker);

        if (_env->block_cache_capacity == 0) {
          ;// do nothing
        } else {
          table_options.block_cache.reset();
          table_options.block_cache = NewLRUCache((uint64_t)_env->block_cache_capacity*1024, BLOCK_CACHE_NUM_SHARD_BITS, false, _env->block_cache_high_priority_ratio);
          ;// invoke manual block_cache
        }

        options.create_if_missing = true;
        table_options.bpk_alloc_type = rocksdb::BitsPerKeyAllocationType::kNaiveMonkeyBpkAlloc;
        table_options.modular_filters = false;
        std::vector<double> bpk_list (_env->num_levels, _env->bits_per_key);
        if (layout) {
          std::vector<double> level_entries(_env->num_levels, 0.0);
          const std::vector<int> levels = layoutLevels(_env);
          for (size_t j = 0; j < levels.size(); j++) level_entries[levels[j]] = _env->layout_entries[j];
          // same marker as getMonkeyBitsPerKeyOfLoadPhase, for exp_resume_lib.sh
          solveMonkeyBitsPerKey(level_entries, _env->bits_per_key, &bpk_list, "Monkey levels from the load phase keys:", running_stats_of);
        } else if (_env->monkey_load_only) {
          getMonkeyBitsPerKeyOfLoadPhase(num_inserts, floor(_env->buffer_size/_env->entry_size), _env->size_ratio,
                  _env->level0_file_num_compaction_trigger, _env->bits_per_key, &bpk_list, bottom_up, running_stats_of);
        } else {
          getNaiveMonkeyBitsPerKey(num_inserts + space_amp, floor(_env->buffer_size/_env->entry_size), _env->size_ratio, 
                  _env->level0_file_num_compaction_trigger, _env->bits_per_key, &bpk_list, bottom_up, false, running_stats_of);
        }
        table_options.naive_monkey_bpk_list = bpk_list;
        options.table_factory.reset(NewBlockBasedTableFactory(table_options));
        options.level_compaction_dynamic_level_bytes = bottom_up;
        s = DB::Open(options, _env->path + "-" + name, &db_monkey);
        if (!s.ok()) std::cerr << s.ToString() << std::endl;
        ingestion_query_track = new QueryTracker();
        std::cout << "Ingesting workload (purely inserts) with " << name << "..." << std::endl;
        ingestWorkload(db_monkey, _env, &options, &table_options, &write_options, &read_options, &flush_options, &env_options, &ingestion_wd, ingestion_query_track, running_stats_of);
        if (!_env->layout_entries.empty()) printLevelSpans(db_monkey, name, running_stats_of);
        s = ReopenDB(db_monkey, options, flush_options);
        if (!s.ok()) std::cerr << s.ToString() << std::endl;
        if (_env->monkey_load_only && !layout) {
          zeroMonkeyBitsPerKeyOfNewLevels(db_monkey, bottom_up, &bpk_list, running_stats_of);
          table_options.naive_monkey_bpk_list = bpk_list;
          options.table_factory.reset(NewBlockBasedTableFactory(table_options));
          s = ReopenDB(db_monkey, options, flush_options);
          if (!s.ok()) std::cerr << s.ToString() << std::endl;
        }
        if (coverage) {
          // Monkey weighted by the part of the key space each level covers (a lookup probes
          // a level only if a file of the level covers its key), computed from the levels
          // as loaded; every level is then rewritten in place so that its filters get the
          // new bits-per-key
          std::vector<double> cov = levelCoverage(db_monkey);
          std::vector<double> ent = levelEntries(db_monkey);
          cov.resize(_env->num_levels, 0.0);
          ent.resize(_env->num_levels, 0.0);
          std::vector<double> cov_bpk(_env->num_levels, _env->bits_per_key);
          solveWeightedMonkeyBitsPerKey(ent, cov, _env->bits_per_key, &cov_bpk, "Coverage-aware Monkey levels:", running_stats_of);
          table_options.naive_monkey_bpk_list = cov_bpk;
          options.table_factory.reset(NewBlockBasedTableFactory(table_options));
          s = ReopenDB(db_monkey, options, flush_options);
          if (!s.ok()) std::cerr << s.ToString() << std::endl;
          s = rewriteLevelsInPlace(db_monkey, options, running_stats_of, name);
          if (!s.ok()) {
            std::cerr << "rewrite of " << name << " failed: " << s.ToString() << std::endl;
            exit(1);
          }
          printLevelBitsPerKey(db_monkey, name + " after rewrite", running_stats_of);
        }
        prepare_query_phase(db_monkey, options, table_options, name);
        get_iostats_context()->Reset();
        get_perf_context()->Reset();
        SetPerfLevel(rocksdb::PerfLevel::kEnableTime);
        get_perf_context()->EnablePerLevelPerfContext();
        QueryTracker *monkey_query_track = new QueryTracker();
        db_monkey->GetOptions().statistics->Reset();
        std::cout << "Executing workload (containing mixed operations) with " << name << "..." << std::endl;
        runWorkload(db_monkey, _env, &options, &table_options, &write_options, &read_options, &flush_options, &env_options, &query_wd, monkey_query_track, running_stats_of);
        SetPerfLevel(kDisable);
        populateQueryTracker(monkey_query_track, db_monkey, table_options, _env, running_stats_of);
        dumpStats(global_monkey_query_tracker, monkey_query_track); 
        if (_env->verbosity > 1) {
          std::string state;
          db_monkey->GetProperty("rocksdb.cfstats-no-file-histogram", &state);
          running_stats_of << state << std::endl;
        }
        running_stats_of << name << " sst hit : " << monkey_query_track->bloom_sst_miss_count << "\t " << name << " tp : " << monkey_query_track->bloom_sst_true_positive_count << std::endl;
        bloom_false_positives = monkey_query_track->bloom_sst_hit_count - monkey_query_track->bloom_sst_true_positive_count;
        running_stats_of << "accessed data blocks (" << name << "): " << monkey_query_track->data_block_read_count << std::endl;
        running_stats_of << "read bytes (" << name << "): " << monkey_query_track->bytes_read << std::endl;
        running_stats_of << "overall false positives (" << name << "): " << bloom_false_positives << std::endl;
        printMissStats(db_monkey, name, monkey_query_track, 0, running_stats_of);
        running_stats_of << std::fixed << std::setprecision(6) << "overall false positive rate (" << name << "): " << 
          bloom_false_positives*100.0/(bloom_false_positives + monkey_query_track->bloom_sst_miss_count) << "%" << std::endl;
        if (monkey_query_track->point_lookups_completed + monkey_query_track->zero_point_lookups_completed > 0) {
          running_stats_of << std::fixed << std::setprecision(6) << "point query latency (" << name << "): " <<  static_cast<double>(monkey_query_track->point_lookups_cost +
          monkey_query_track->zero_point_lookups_cost)/(monkey_query_track->point_lookups_completed + monkey_query_track->zero_point_lookups_completed)/1000000 << " (ms/query)" << std::endl;
        }
        if (monkey_query_track->inserts_completed + monkey_query_track->updates_completed + monkey_query_track->point_deletes_completed > 0) {
          running_stats_of << std::fixed << std::setprecision(6) << "ingestion latency (" << name << "): " <<  static_cast<double>(monkey_query_track->inserts_cost +
          monkey_query_track->updates_cost + monkey_query_track->point_deletes_cost)/(monkey_query_track->inserts_completed + monkey_query_track->updates_completed + monkey_query_track->point_deletes_completed)/1000000 << " (ms/ops)" << std::endl;
        }
        if (monkey_query_track->total_completed > 0) {
          running_stats_of << std::fixed << std::setprecision(6) << "avg operation latency (" << name << "): " <<  static_cast<double>(monkey_query_track->workload_exec_time)/monkey_query_track->total_completed/1000000 << " (ms/ops)" << std::endl;
        }
        printBFBitsPerKey(db_monkey, running_stats_of);
        delete monkey_query_track;
        delete ingestion_query_track;
        ingestion_query_track = NULL;
        get_perf_context()->ClearPerLevelPerfContext();
        CloseDB(db_monkey, flush_options);
        drop_db(_env->path + "-" + name);
      }
      options.level_compaction_dynamic_level_bytes = _env->level_compaction_dynamic_level_bytes;
    }
    };

    if (_env->only_monkey) {
      // rerun of Monkey alone in a finished run: the block cache comes from the
      // index and filter size of RocksDB recorded by that run (--bcc_meta_bytes),
      // so that it stays the same as for the other methods of the run
      if (_env->bcc_metadata_ratio <= 0 || _env->bcc_metadata_bytes == 0) {
        std::cerr << "--only_monkey needs --bcc_meta_ratio and --bcc_meta_bytes" << std::endl;
        exit(1);
      }
      _env->block_cache_capacity = (int) ceil(_env->bcc_metadata_ratio * _env->bcc_metadata_bytes / 1024.0);
      running_stats_of << "only Monkey\t block cache metadata (bytes): " << _env->bcc_metadata_bytes
                       << "\t block cache (KB): " << _env->block_cache_capacity << std::endl;
      delete ingestion_query_track;
      ingestion_query_track = NULL;
      run_monkey();
      continue;
    }
 
   
    QueryTracker *query_track = new QueryTracker();
     
    s = DB::Open(options, _env->path, &db);
    if (!s.ok()) std::cerr << s.ToString() << std::endl;
    assert(s.ok());
   
    get_perf_context()->ClearPerLevelPerfContext();
    
    
    // Run workload
    std::cout << "Ingesting workload (purely inserts) with default RocksDB..." << std::endl;
    ingestWorkload(db, _env, &options, &table_options, &write_options, &read_options, &flush_options, &env_options, &ingestion_wd, ingestion_query_track, running_stats_of);
    if (!_env->layout_entries.empty()) printLevelSpans(db, "rocksdb", running_stats_of);
    
    s = CloseDB(db, flush_options);
    assert(s.ok());
    
    s= DB::Open(options, _env->path, &db);
    assert(s.ok());

    if (_env->bcc_metadata_ratio > 0) {
      // every method gets the same block cache: a multiple of the index and
      // filter size of RocksDB (same bits-per-key for every file), or of the
      // given size, so that the block cache can be kept across bits-per-key
      uint64_t properties_bytes = getIndexAndFilterSize(db);
      CloseDB(db, flush_options);
      uint64_t metadata_bytes = _env->bcc_metadata_bytes > 0 ? _env->bcc_metadata_bytes : properties_bytes;
      if (!_env->sst_dump_path.empty()) {
        metadata_bytes = getIndexAndFilterSizeBySstDump(_env->sst_dump_path, _env->path);
        if (metadata_bytes == 0) {
          std::cerr << "sst_dump failed: " << _env->sst_dump_path << " on " << _env->path << std::endl;
          exit(1);
        }
        running_stats_of << "index and filter size of RocksDB by sst_dump (bytes): " << metadata_bytes << std::endl;
      }
      _env->block_cache_capacity = (int) ceil(_env->bcc_metadata_ratio * metadata_bytes / 1024.0);
      running_stats_of << "index and filter size of RocksDB (bytes): " << properties_bytes
                       << "\t block cache metadata (bytes): " << metadata_bytes
                       << "\t block cache (KB): " << _env->block_cache_capacity << std::endl;
      table_options.block_cache = NewLRUCache((uint64_t)_env->block_cache_capacity*1024, BLOCK_CACHE_NUM_SHARD_BITS, false, _env->block_cache_high_priority_ratio);
      options.table_factory.reset(NewBlockBasedTableFactory(table_options));
      s = DB::Open(options, _env->path, &db);
      assert(s.ok());
    }

    prepare_query_phase(db, options, table_options, "rocksdb");
    get_perf_context()->Reset();
    get_iostats_context()->Reset();
    db->GetOptions().statistics->Reset();
    db->GetOptions().statistics = ROCKSDB_NAMESPACE::CreateDBStatistics();
    get_perf_context()->EnablePerLevelPerfContext();
    SetPerfLevel(rocksdb::PerfLevel::kEnableTime);
    std::cout << "Executing workload (containing mixed operations) with default RocksDB..." << std::endl;
    runWorkload(db, _env, &options, &table_options, &write_options, &read_options, &flush_options, &env_options, &query_wd, query_track, running_stats_of);
    
    // Collect stats after per run
    SetPerfLevel(kDisable);
    
    populateQueryTracker(query_track, db, table_options, _env, running_stats_of);
    if (_env->verbosity > 1) {
      std::string state;
      db->GetProperty("rocksdb.cfstats-no-file-histogram", &state);
      running_stats_of << state << std::endl;
    }

    std::vector<std::string> live_files;
    uint64_t manifest_filesize;
    db->GetLiveFiles(live_files, &manifest_filesize);
    uint32_t num_live_files = live_files.size();

    // see our paper for how we obtain this estimation and we maintain approximately 15 64-byte meta infor for each VersionStorageInfo instance
    // the window of each file has mnemosyne_plus_window_size entries (see below)
    const int mnemosyne_plus_window_size = 16;
    int estimated_extra_memory_for_mnemosyne = num_live_files * (mnemosyne_plus_window_size * (64 + 4)/8) + (64 * 15);
  
    dumpStats(&global_query_tracker, query_track);    // dump stat of each run into acmulative stat
    bloom_false_positives = query_track->bloom_sst_hit_count - query_track->bloom_sst_true_positive_count;
    running_stats_of << "accessed data blocks: " << query_track->data_block_read_count << std::endl;
    running_stats_of << "read bytes: " << query_track->bytes_read << std::endl;
    running_stats_of << "overall false positives: " << bloom_false_positives  << std::endl;
    printMissStats(db, "rocksdb", query_track, 0, running_stats_of);
    running_stats_of << std::fixed << std::setprecision(6) << "overall false positive rate: " << 
      bloom_false_positives*100.0/(bloom_false_positives + query_track->bloom_sst_miss_count) << "%" << std::endl;
    if (query_track->point_lookups_completed + query_track->zero_point_lookups_completed > 0) {
      running_stats_of << std::fixed << std::setprecision(6) << "point query latency: " <<  static_cast<double>(query_track->point_lookups_cost +
      query_track->zero_point_lookups_cost)/(query_track->point_lookups_completed + query_track->zero_point_lookups_completed)/1000000 << " (ms/query)" << std::endl;
    }
    if (query_track->total_completed > 0) {
      running_stats_of << std::fixed << std::setprecision(6) << "avg operation latency: " <<  static_cast<double>(query_track->workload_exec_time)/query_track->total_completed/1000000 << " (ms/ops)" << std::endl;
    }
    if (query_track->inserts_completed + query_track->updates_completed + query_track->point_deletes_completed > 0) {
      running_stats_of << std::fixed << std::setprecision(6) << "ingestion latency: " <<  static_cast<double>(query_track->inserts_cost +
      query_track->updates_cost + query_track->point_deletes_cost)/(query_track->inserts_completed + query_track->updates_completed + query_track->point_deletes_completed)/1000000 << " (ms/ops)" << std::endl;
    }
    delete query_track;
    delete ingestion_query_track;
    ingestion_query_track = NULL;
    ReopenDB(db, options, flush_options);
    get_perf_context()->ClearPerLevelPerfContext();
    CloseDB(db, flush_options);
    drop_db(_env->path);

    run_partitioned();
    run_monkey();


    if (!_env->skip_mnemosyne) {
    if (_env->block_cache_capacity == 0) {
      ;// do nothing
    } else {
      table_options.block_cache.reset();
      //table_options.block_cache = NewLRUCache(std::max((uint64_t)_env->block_cache_capacity*1024, (uint64_t)estimated_extra_memory_for_mnemosyne) - estimated_extra_memory_for_mnemosyne, -1, false, _env->block_cache_high_priority_ratio);
      table_options.block_cache = NewLRUCache((uint64_t)_env->block_cache_capacity*1024, BLOCK_CACHE_NUM_SHARD_BITS, false, _env->block_cache_high_priority_ratio);
      ;// invoke manual block_cache
    }

    options.create_if_missing = true;
    table_options.bpk_alloc_type = rocksdb::BitsPerKeyAllocationType::kMnemosyneBpkAlloc;
    table_options.modular_filters = true;
    table_options.max_bits_per_key_granularity = _env->bits_per_key;
    table_options.max_modulars = 5;
    table_options.no_filter_optimize_for_level0 = false;
    options.table_factory.reset(NewBlockBasedTableFactory(table_options));
    s = DB::Open(options, _env->path + "-mnemosyne", &db_mnemosyne);
    if (!s.ok()) std::cerr << s.ToString() << std::endl;
    ingestion_query_track = new QueryTracker();
    std::cout << "Ingesting workload (purely inserts) with mnemosyne..." << std::endl;
    ingestWorkload(db_mnemosyne, _env, &options, &table_options, &write_options, &read_options, &flush_options, &env_options, &ingestion_wd, ingestion_query_track, running_stats_of);
    if (!_env->layout_entries.empty()) printLevelSpans(db_mnemosyne, "mnemosyne", running_stats_of);
    s = ReopenDB(db_mnemosyne, options, flush_options);
    // "dir/." and not "dir/*": with tens of thousands of SST files the expanded list
    // can exceed ARG_MAX, and Mnemosyne+ would then open a new, empty database
    std::string copy_cmd = "mkdir -p " + _env->path + "-mnemosyne-plus/ && cp -r " + _env->path + "-mnemosyne/. " + _env->path + "-mnemosyne-plus/";
    if (system(copy_cmd.c_str()) != 0) {
      std::cerr << "failed to copy the database of Mnemosyne for Mnemosyne+: " << copy_cmd << std::endl;
      exit(1);
    }
    if (!s.ok()) std::cerr << s.ToString() << std::endl;
    prepare_query_phase(db_mnemosyne, options, table_options, "mnemosyne");
    get_iostats_context()->Reset();
    get_perf_context()->Reset();
    SetPerfLevel(rocksdb::PerfLevel::kEnableTime);
    get_perf_context()->EnablePerLevelPerfContext();
    QueryTracker *mnemosyne_query_track = new QueryTracker();
    db_mnemosyne->GetOptions().statistics->Reset();
    db_mnemosyne->GetOptions().statistics = ROCKSDB_NAMESPACE::CreateDBStatistics();
    // TraceOptions trace_opt;
    // db_monkey->StartIOTrace(trace_opt, std::move(trace_writer));
    std::cout << "Executing workload (containing mixed operations) with mnemosyne..." << std::endl;
    runWorkload(db_mnemosyne, _env, &options, &table_options, &write_options, &read_options, &flush_options, &env_options, &query_wd, mnemosyne_query_track, running_stats_of);
    // db_monkey->EndIOTrace();
    SetPerfLevel(kDisable);
    running_stats_of << "bytes read: " << get_iostats_context()->bytes_read << std::endl;
    populateQueryTracker(mnemosyne_query_track, db_mnemosyne, table_options, _env, running_stats_of);
    dumpStats(&global_mnemosyne_query_tracker, mnemosyne_query_track); 
    if (_env->verbosity > 1) {
      std::string state;
      db_mnemosyne->GetProperty("rocksdb.cfstats-no-file-histogram", &state);
      running_stats_of << state << std::endl;
    }
    running_stats_of << "mnemosyne sst hit : " << mnemosyne_query_track->bloom_sst_miss_count << "\t mnemosyne tp : " << mnemosyne_query_track->bloom_sst_true_positive_count << std::endl;
    bloom_false_positives = mnemosyne_query_track->bloom_sst_hit_count - mnemosyne_query_track->bloom_sst_true_positive_count;
    running_stats_of << "used data blocks (mnemosyne): " << mnemosyne_query_track->data_block_read_count << std::endl;
    running_stats_of << "accessed data blocks (mnemosyne): " << mnemosyne_query_track->data_block_read_count << std::endl;
    running_stats_of << "read bytes (mnemosyne): " << mnemosyne_query_track->bytes_read << std::endl;
    running_stats_of << "overall false positives (mnemosyne): " << bloom_false_positives << std::endl;
    printMissStats(db_mnemosyne, "mnemosyne", mnemosyne_query_track, 0, running_stats_of);
    running_stats_of << std::fixed << std::setprecision(6) << "overall false positive rate (mnemosyne): " << 
      bloom_false_positives*100.0/(bloom_false_positives + mnemosyne_query_track->bloom_sst_miss_count) << "%" << std::endl;
    if (mnemosyne_query_track->point_lookups_completed + mnemosyne_query_track->zero_point_lookups_completed > 0) {
      running_stats_of << std::fixed << std::setprecision(6) << "point query latency (mnemosyne): " <<  static_cast<double>(mnemosyne_query_track->point_lookups_cost +
      mnemosyne_query_track->zero_point_lookups_cost)/(mnemosyne_query_track->point_lookups_completed + mnemosyne_query_track->zero_point_lookups_completed)/1000000 << " (ms/query)" << std::endl;
    }
    if (mnemosyne_query_track->inserts_completed + mnemosyne_query_track->updates_completed + mnemosyne_query_track->point_deletes_completed > 0) {
      running_stats_of << std::fixed << std::setprecision(6) << "ingestion latency (mnemosyne): " <<  static_cast<double>(mnemosyne_query_track->inserts_cost +
      mnemosyne_query_track->updates_cost + mnemosyne_query_track->point_deletes_cost)/(mnemosyne_query_track->inserts_completed + mnemosyne_query_track->updates_completed + mnemosyne_query_track->point_deletes_completed)/1000000 << " (ms/ops)" << std::endl;
    }
    if (mnemosyne_query_track->total_completed > 0) {
      running_stats_of << std::fixed << std::setprecision(6) << "avg operation latency (mnemosyne): " <<  static_cast<double>(mnemosyne_query_track->workload_exec_time)/mnemosyne_query_track->total_completed/1000000 << " (ms/ops)" << std::endl;
    }
    printBFBitsPerKey(db_mnemosyne, running_stats_of);
    // if (db_mnemosyne->GetOptions().statistics) {
    //   running_stats_of << db_mnemosyne->GetOptions().statistics->getHistogramString(TABLE_OPEN_PREFETCH_TAIL_READ_BYTES) << std::endl;
    // }
    delete mnemosyne_query_track;
    delete ingestion_query_track;
    ingestion_query_track = NULL;
    CloseDB(db_mnemosyne, flush_options);
    drop_db(_env->path + "-mnemosyne");

    if (_env->block_cache_capacity == 0) {
      ;// do nothing
    } else {
      table_options.block_cache.reset();
      table_options.block_cache = NewLRUCache(std::max((uint64_t)_env->block_cache_capacity*1024, (uint64_t)estimated_extra_memory_for_mnemosyne) - estimated_extra_memory_for_mnemosyne, BLOCK_CACHE_NUM_SHARD_BITS, false, _env->block_cache_high_priority_ratio);
      ;// invoke manual block_cache
    }

    table_options.bpk_alloc_type = rocksdb::BitsPerKeyAllocationType::kMnemosynePlusBpkAlloc;
    table_options.modular_filters = true;
    table_options.max_bits_per_key_granularity = _env->bits_per_key;
    table_options.max_modulars = 5;
    table_options.no_filter_optimize_for_level0 = false;
    options.point_reads_track_method = rocksdb::PointReadsTrackMethod::kDynamicCompactionAwareTrack;
    options.table_factory.reset(NewBlockBasedTableFactory(table_options));
    options.track_point_read_number_window_size = mnemosyne_plus_window_size;
    s = DB::Open(options, _env->path + "-mnemosyne-plus", &db_mnemosyne_plus);
    //if (!s.ok()) std::cerr << s.ToString() << std::endl;
    //ingestion_query_track = new QueryTracker();
    // The db instance can be copied by the one generated by insert-only mnemosyne instance
    //runWorkload(db_mnemosyne_plus, _env, &options, &table_options, &write_options, &read_options, &flush_options, &env_options, &ingestion_wd, ingestion_query_track);
    //s = ReopenDB(db_mnemosyne_plus, options, flush_options);
    if (!s.ok()) std::cerr << s.ToString() << std::endl;
    prepare_query_phase(db_mnemosyne_plus, options, table_options, "mnemosyne-plus");
    get_iostats_context()->Reset();
    get_perf_context()->Reset();
    get_perf_context()->ClearPerLevelPerfContext();
    get_perf_context()->EnablePerLevelPerfContext();
    SetPerfLevel(rocksdb::PerfLevel::kEnableTime);
    QueryTracker *mnemosyne_plus_query_track = new QueryTracker();
    db_mnemosyne_plus->GetOptions().statistics->Reset();
    db_mnemosyne_plus->GetOptions().statistics = ROCKSDB_NAMESPACE::CreateDBStatistics();
    std::cout << "Executing workload (containing mixed operations) with mnemosyne-plus (database duplicated from the one ingested using mnemosyne to save time)..." << std::endl;
    runWorkload(db_mnemosyne_plus, _env, &options, &table_options, &write_options, &read_options, &flush_options, &env_options, &query_wd, mnemosyne_plus_query_track, running_stats_of);
    
    SetPerfLevel(kDisable);
    populateQueryTracker(mnemosyne_plus_query_track, db_mnemosyne_plus, table_options, _env, running_stats_of);
    dumpStats(&global_mnemosyne_plus_query_tracker, mnemosyne_plus_query_track); 
    if (_env->verbosity > 1) {
      std::string state;
      db_mnemosyne_plus->GetProperty("rocksdb.cfstats-no-file-histogram", &state);
      running_stats_of << state << std::endl;
    }
    bloom_false_positives = mnemosyne_plus_query_track->bloom_sst_hit_count - mnemosyne_plus_query_track->bloom_sst_true_positive_count;
    running_stats_of << "accessed data blocks (mnemosyne-plus): " << mnemosyne_plus_query_track->data_block_read_count << std::endl;
    running_stats_of << "read bytes (mnemosyne-plus): " << mnemosyne_plus_query_track->bytes_read << std::endl;
    running_stats_of << "used data blocks (mnemosyne-plus): " << mnemosyne_plus_query_track->data_block_read_count << std::endl;
    running_stats_of << "overall false positives (mnemosyne-plus): " << bloom_false_positives << std::endl;
    printMissStats(db_mnemosyne_plus, "mnemosyne-plus", mnemosyne_plus_query_track, 0, running_stats_of);
    running_stats_of << std::fixed << std::setprecision(6) << "overall false positive rate (mnemosyne-plus): " << 
      bloom_false_positives*100.0/(bloom_false_positives + mnemosyne_plus_query_track->bloom_sst_miss_count) << "%" << std::endl;
    if (mnemosyne_plus_query_track->point_lookups_completed + mnemosyne_plus_query_track->zero_point_lookups_completed > 0) {
      running_stats_of << std::fixed << std::setprecision(6) << "point query latency (mnemosyne-plus): " <<  static_cast<double>(mnemosyne_plus_query_track->point_lookups_cost +
      mnemosyne_plus_query_track->zero_point_lookups_cost)/(mnemosyne_plus_query_track->point_lookups_completed + mnemosyne_plus_query_track->zero_point_lookups_completed)/1000000 << " (ms/query)" << std::endl;
    }
    if (mnemosyne_plus_query_track->total_completed > 0) {
      running_stats_of << std::fixed << std::setprecision(6) << "avg operation latency (mnemosyne-plus): " <<  static_cast<double>(mnemosyne_plus_query_track->workload_exec_time)/mnemosyne_plus_query_track->total_completed/1000000 << " (ms/ops)" << std::endl;
    }
    if (mnemosyne_plus_query_track->inserts_completed + mnemosyne_plus_query_track->updates_completed + mnemosyne_plus_query_track->point_deletes_completed > 0) {
      running_stats_of << std::fixed << std::setprecision(6) << "ingestion latency (mnemosyne-plus): " <<  static_cast<double>(mnemosyne_plus_query_track->inserts_cost +
      mnemosyne_plus_query_track->updates_cost + mnemosyne_plus_query_track->point_deletes_cost)/(mnemosyne_plus_query_track->inserts_completed + mnemosyne_plus_query_track->updates_completed + mnemosyne_plus_query_track->point_deletes_completed)/1000000 << " (ms/ops)" << std::endl;
    }
    running_stats_of << "num skipped times :" << get_perf_context()->num_skipped_times << std::endl;
    s = BackgroundJobMayAllCompelte(db_mnemosyne_plus);
    assert(s.ok());
    printBFBitsPerKey(db_mnemosyne_plus, running_stats_of);
    // if (db_mnemosyne_plus->GetOptions().statistics) {
    //   running_stats_of << db_mnemosyne_plus->GetOptions().statistics->getHistogramString(TABLE_OPEN_PREFETCH_TAIL_READ_BYTES) << std::endl;
    // }
    delete mnemosyne_plus_query_track;

    CloseDB(db_mnemosyne_plus, flush_options);
    drop_db(_env->path + "-mnemosyne-plus");
    }  // !skip_mnemosyne

    // ------------------------------------------------------------------
    // ElasticBF (Li et al., USENIX ATC'19). The database has to be ingested
    // separately because its SST files carry filter units instead of the
    // regular filter. Memory: units are kept outside the block cache, so the
    // block cache is shrunk by the unit memory budget (bits_per_key x #keys)
    // and by the segment metadata (#segments x --ebf_seg_meta_bytes)
    // to keep the total memory equal to the baseline, where filters live in
    // the block cache (disable with --ebf_keep_bcc).
    // ------------------------------------------------------------------
    if (_env->run_elasticbf) {
      Options ebf_options = options;
      ebf_options.create_if_missing = true;
      ebf_options.point_reads_track_method = _env->point_reads_track_method;
      ebf_options.track_point_read_number_window_size = _env->track_point_read_number_window_size;
      BlockBasedTableOptions ebf_table_options = table_options;
      configElasticBF(_env, &ebf_table_options);
      if (_env->block_cache_capacity != 0) {
        ebf_table_options.block_cache = NewLRUCache((uint64_t)_env->block_cache_capacity*1024, BLOCK_CACHE_NUM_SHARD_BITS, false, _env->block_cache_high_priority_ratio);
      }
      ebf_options.table_factory.reset(NewBlockBasedTableFactory(ebf_table_options));
      ebf_options.statistics = ROCKSDB_NAMESPACE::CreateDBStatistics();
      s = DB::Open(ebf_options, _env->path + "-elasticbf", &db_elasticbf);
      if (!s.ok()) std::cerr << s.ToString() << std::endl;
      assert(s.ok());
      ingestion_query_track = new QueryTracker();
      std::cout << "Ingesting workload (purely inserts) with ElasticBF..." << std::endl;
      ingestWorkload(db_elasticbf, _env, &ebf_options, &ebf_table_options, &write_options, &read_options, &flush_options, &env_options, &ingestion_wd, ingestion_query_track, running_stats_of);
      if (!_env->layout_entries.empty()) printLevelSpans(db_elasticbf, "elasticbf", running_stats_of);
      s = BackgroundJobMayAllCompelte(db_elasticbf);
      uint64_t ebf_budget_bytes = getElasticBFBudgetBytes(ebf_options);
      uint64_t ebf_seg_meta_bytes = getElasticBFNumSegments(ebf_options) * _env->ebf_seg_meta_bytes;
      CloseDB(db_elasticbf, flush_options);
      delete ingestion_query_track;
      ingestion_query_track = NULL;

      if (_env->block_cache_capacity != 0) {
        uint64_t bcc = (uint64_t)_env->block_cache_capacity*1024;
        if (!_env->ebf_keep_block_cache) {
          uint64_t charged = ebf_budget_bytes + ebf_seg_meta_bytes;
          bcc = bcc > charged ? bcc - charged : 0;
        }
        running_stats_of << "elasticbf unit memory budget (bytes): " << ebf_budget_bytes << "\t segment metadata (bytes): " << ebf_seg_meta_bytes << "\t block cache (bytes): " << bcc << std::endl;
        ebf_table_options.block_cache = NewLRUCache(bcc, BLOCK_CACHE_NUM_SHARD_BITS, false, _env->block_cache_high_priority_ratio);
      }
      ebf_table_options.elastic_bf_manager.reset();
      ebf_options.table_factory.reset(NewBlockBasedTableFactory(ebf_table_options));
      ebf_options.statistics = ROCKSDB_NAMESPACE::CreateDBStatistics();
      s = DB::Open(ebf_options, _env->path + "-elasticbf", &db_elasticbf);
      if (!s.ok()) std::cerr << s.ToString() << std::endl;
      assert(s.ok());
      prepare_query_phase(db_elasticbf, ebf_options, ebf_table_options, "elasticbf");
      db_elasticbf->GetOptions().statistics->Reset();
      ResetElasticBFCounters(ebf_options.table_factory.get());
      get_iostats_context()->Reset();
      get_perf_context()->Reset();
      get_perf_context()->ClearPerLevelPerfContext();
      get_perf_context()->EnablePerLevelPerfContext();
      SetPerfLevel(rocksdb::PerfLevel::kEnableTime);
      QueryTracker *elasticbf_query_track = new QueryTracker();
      std::cout << "Executing workload (containing mixed operations) with ElasticBF..." << std::endl;
      runWorkload(db_elasticbf, _env, &ebf_options, &ebf_table_options, &write_options, &read_options, &flush_options, &env_options, &query_wd, elasticbf_query_track, running_stats_of);
      SetPerfLevel(kDisable);
      populateQueryTracker(elasticbf_query_track, db_elasticbf, ebf_table_options, _env, running_stats_of);
      if (!_env->ebf_sync_load) {
        // Units loaded by ElasticBF's background thread are not visible in this
        // thread's iostats context; count them as read bytes of the workload.
        ElasticBFStatistics ebf_st;
        if (GetElasticBFStatistics(ebf_options.table_factory.get(), &ebf_st).ok()) {
          elasticbf_query_track->bytes_read += ebf_st.unit_load_bytes;
        }
      }
      dumpStats(&global_elasticbf_query_tracker, elasticbf_query_track);
      if (_env->verbosity > 1) {
        std::string state;
        db_elasticbf->GetProperty("rocksdb.cfstats-no-file-histogram", &state);
        running_stats_of << state << std::endl;
      }
      bloom_false_positives = elasticbf_query_track->bloom_sst_hit_count - elasticbf_query_track->bloom_sst_true_positive_count;
      running_stats_of << "accessed data blocks (elasticbf): " << elasticbf_query_track->data_block_read_count << std::endl;
      running_stats_of << "read bytes (elasticbf): " << elasticbf_query_track->bytes_read << std::endl;
      running_stats_of << "used data blocks (elasticbf): " << elasticbf_query_track->data_block_read_count << std::endl;
      running_stats_of << "overall false positives (elasticbf): " << bloom_false_positives << std::endl;
      {
        ElasticBFStatistics ebf_st;
        uint64_t ebf_unit_loads = 0;
        if (GetElasticBFStatistics(ebf_options.table_factory.get(), &ebf_st).ok()) {
          ebf_unit_loads = ebf_st.unit_loads;
        }
        printMissStats(db_elasticbf, "elasticbf", elasticbf_query_track, ebf_unit_loads, running_stats_of);
      }
      running_stats_of << std::fixed << std::setprecision(6) << "overall false positive rate (elasticbf): " <<
        bloom_false_positives*100.0/(bloom_false_positives + elasticbf_query_track->bloom_sst_miss_count) << "%" << std::endl;
      if (elasticbf_query_track->point_lookups_completed + elasticbf_query_track->zero_point_lookups_completed > 0) {
        running_stats_of << std::fixed << std::setprecision(6) << "point query latency (elasticbf): " <<  static_cast<double>(elasticbf_query_track->point_lookups_cost +
        elasticbf_query_track->zero_point_lookups_cost)/(elasticbf_query_track->point_lookups_completed + elasticbf_query_track->zero_point_lookups_completed)/1000000 << " (ms/query)" << std::endl;
      }
      if (elasticbf_query_track->total_completed > 0) {
        running_stats_of << std::fixed << std::setprecision(6) << "avg operation latency (elasticbf): " <<  static_cast<double>(elasticbf_query_track->workload_exec_time)/elasticbf_query_track->total_completed/1000000 << " (ms/ops)" << std::endl;
      }
      if (elasticbf_query_track->inserts_completed + elasticbf_query_track->updates_completed + elasticbf_query_track->point_deletes_completed > 0) {
        running_stats_of << std::fixed << std::setprecision(6) << "ingestion latency (elasticbf): " <<  static_cast<double>(elasticbf_query_track->inserts_cost +
        elasticbf_query_track->updates_cost + elasticbf_query_track->point_deletes_cost)/(elasticbf_query_track->inserts_completed + elasticbf_query_track->updates_completed + elasticbf_query_track->point_deletes_completed)/1000000 << " (ms/ops)" << std::endl;
      }
      s = BackgroundJobMayAllCompelte(db_elasticbf);
      printElasticBFStats(ebf_options, running_stats_of);
      delete elasticbf_query_track;
      CloseDB(db_elasticbf, flush_options);
      drop_db(_env->path + "-elasticbf");
    }

    // ------------------------------------------------------------------
    // SHaMBa (Mun et al., ADMS'22): modular Bloom filters with utility-based
    // module skipping. The database is ingested separately because its SST
    // files store the filter as several modules.
    // ------------------------------------------------------------------
    if (_env->run_shamba) {
      Options shamba_options = options;
      shamba_options.create_if_missing = true;
      shamba_options.level_compaction_dynamic_level_bytes = _env->level_compaction_dynamic_level_bytes;
      BlockBasedTableOptions shamba_table_options = table_options;
      configShamba(_env, &shamba_options, &shamba_table_options);
      if (_env->block_cache_capacity != 0) {
        shamba_table_options.block_cache = NewLRUCache((uint64_t)_env->block_cache_capacity*1024, BLOCK_CACHE_NUM_SHARD_BITS, false, _env->block_cache_high_priority_ratio);
      }
      shamba_options.table_factory.reset(NewBlockBasedTableFactory(shamba_table_options));
      shamba_options.statistics = ROCKSDB_NAMESPACE::CreateDBStatistics();
      s = DB::Open(shamba_options, _env->path + "-shamba", &db_shamba);
      if (!s.ok()) std::cerr << s.ToString() << std::endl;
      assert(s.ok());
      ingestion_query_track = new QueryTracker();
      std::cout << "Ingesting workload (purely inserts) with SHaMBa..." << std::endl;
      ingestWorkload(db_shamba, _env, &shamba_options, &shamba_table_options, &write_options, &read_options, &flush_options, &env_options, &ingestion_wd, ingestion_query_track, running_stats_of);
      if (!_env->layout_entries.empty()) printLevelSpans(db_shamba, "shamba", running_stats_of);
      s = ReopenDB(db_shamba, shamba_options, flush_options);
      if (!s.ok()) std::cerr << s.ToString() << std::endl;
      prepare_query_phase(db_shamba, shamba_options, shamba_table_options, "shamba");
      get_iostats_context()->Reset();
      get_perf_context()->Reset();
      get_perf_context()->ClearPerLevelPerfContext();
      get_perf_context()->EnablePerLevelPerfContext();
      SetPerfLevel(rocksdb::PerfLevel::kEnableTime);
      QueryTracker *shamba_query_track = new QueryTracker();
      db_shamba->GetOptions().statistics->Reset();
      std::cout << "Executing workload (containing mixed operations) with SHaMBa..." << std::endl;
      runWorkload(db_shamba, _env, &shamba_options, &shamba_table_options, &write_options, &read_options, &flush_options, &env_options, &query_wd, shamba_query_track, running_stats_of);
      SetPerfLevel(kDisable);
      populateQueryTracker(shamba_query_track, db_shamba, shamba_table_options, _env, running_stats_of);
      dumpStats(&global_shamba_query_tracker, shamba_query_track);
      if (_env->verbosity > 1) {
        std::string state;
        db_shamba->GetProperty("rocksdb.cfstats-no-file-histogram", &state);
        running_stats_of << state << std::endl;
      }
      bloom_false_positives = shamba_query_track->bloom_sst_hit_count - shamba_query_track->bloom_sst_true_positive_count;
      running_stats_of << "accessed data blocks (shamba): " << shamba_query_track->data_block_read_count << std::endl;
      running_stats_of << "read bytes (shamba): " << shamba_query_track->bytes_read << std::endl;
      running_stats_of << "overall false positives (shamba): " << bloom_false_positives << std::endl;
      printMissStats(db_shamba, "shamba", shamba_query_track, 0, running_stats_of);
      running_stats_of << std::fixed << std::setprecision(6) << "overall false positive rate (shamba): " <<
        bloom_false_positives*100.0/(bloom_false_positives + shamba_query_track->bloom_sst_miss_count) << "%" << std::endl;
      if (shamba_query_track->point_lookups_completed + shamba_query_track->zero_point_lookups_completed > 0) {
        running_stats_of << std::fixed << std::setprecision(6) << "point query latency (shamba): " <<  static_cast<double>(shamba_query_track->point_lookups_cost +
        shamba_query_track->zero_point_lookups_cost)/(shamba_query_track->point_lookups_completed + shamba_query_track->zero_point_lookups_completed)/1000000 << " (ms/query)" << std::endl;
      }
      if (shamba_query_track->total_completed > 0) {
        running_stats_of << std::fixed << std::setprecision(6) << "avg operation latency (shamba): " <<  static_cast<double>(shamba_query_track->workload_exec_time)/shamba_query_track->total_completed/1000000 << " (ms/ops)" << std::endl;
      }
      if (shamba_query_track->inserts_completed + shamba_query_track->updates_completed + shamba_query_track->point_deletes_completed > 0) {
        running_stats_of << std::fixed << std::setprecision(6) << "ingestion latency (shamba): " <<  static_cast<double>(shamba_query_track->inserts_cost +
        shamba_query_track->updates_cost + shamba_query_track->point_deletes_cost)/(shamba_query_track->inserts_completed + shamba_query_track->updates_completed + shamba_query_track->point_deletes_completed)/1000000 << " (ms/ops)" << std::endl;
      }
      // lookups on a file for which SHaMBa skipped the whole filter
      running_stats_of << "shamba whole filter skipped times: " << get_perf_context()->num_skipped_times << std::endl;
      s = BackgroundJobMayAllCompelte(db_shamba);
      printBFBitsPerKey(db_shamba, running_stats_of);
      delete shamba_query_track;
      delete ingestion_query_track;
      ingestion_query_track = NULL;
      get_perf_context()->ClearPerLevelPerfContext();
      CloseDB(db_shamba, flush_options);
      drop_db(_env->path + "-shamba");
    }

    running_stats_of << "End of experiment run: " << i+1 << std::endl;
    running_stats_of << std::endl;

    if (_env->block_cache_capacity == 0) {
      ;// do nothing
    } else {
      table_options.block_cache.reset();
      table_options.block_cache = NewLRUCache((uint64_t)_env->block_cache_capacity*1024, BLOCK_CACHE_NUM_SHARD_BITS, false, _env->block_cache_high_priority_ratio);
      ;// invoke manual block_cache
    }
  }
  return 0;
}



int parse_arguments2(int argc, char *argv[], EmuEnv* _env) {
  args::ArgumentParser parser("RocksDB_parser.", "");

  args::Group group1(parser, "This group is all exclusive:", args::Group::Validators::DontCare);
  args::Group group4(parser, "Optional switches and parameters:", args::Group::Validators::DontCare);
  args::ValueFlag<int> size_ratio_cmd(group1, "T", "The size ratio of two adjacent levels  [def: 2]", {'T', "size_ratio"});
  args::ValueFlag<int> buffer_size_in_pages_cmd(group1, "P", "The number of pages that can fit into a buffer [def: 128]", {'P', "buffer_size_in_pages"});
  args::ValueFlag<int> entries_per_page_cmd(group1, "B", "The number of entries that fit into a page [def: 128]", {'B', "entries_per_page"});
  args::ValueFlag<int> entry_size_cmd(group1, "E", "The size of a key-value pair inserted into DB [def: 128 B]", {'E', "entry_size"});
  args::ValueFlag<long> buffer_size_cmd(group1, "M", "The size of a buffer that is configured manually [def: 2 MB]", {'M', "memory_size"});
  args::ValueFlag<int> file_to_memtable_size_ratio_cmd(group1, "file_to_memtable_size_ratio", "The size of a file over the size of configured buffer size [def: 1]", {'f', "file_to_memtable_size_ratio"});
  args::ValueFlag<long> file_size_cmd(group1, "file_size", "The size of a file that is configured manually [def: 2 MB]", {'F', "file_size"});
  args::ValueFlag<long> level0_file_num_compaction_trigger_cmd(group1, "#files in level0", "The number of files to trigger level-0 compaction. [def: 4]", {"l0_files", "level0_files_cmpct_trigger"});
  args::ValueFlag<int> compaction_pri_cmd(group1, "compaction_pri", "[Compaction priority: 1 for kMinOverlappingRatio, 2 for kByCompensatedSize, 3 for kOldestLargestSeqFirst, 4 for kOldestSmallestSeqFirst; def: 2]", {'C', "compaction_pri"});
  args::ValueFlag<int> compaction_style_cmd(group1, "compaction_style", "[Compaction style: 1 for kCompactionStyleLevel, 2 for kCompactionStyleUniversal, 3 for kCompactionStyleFIFO, 4 for kCompactionStyleNone; def: 1]", {'c', "compaction_style"});
  args::ValueFlag<double> bits_per_key_cmd(group1, "bits_per_key", "The number of bits per key assigned to Bloom filter [def: 10]", {'b', "bits_per_key"});
  args::Flag no_dynamic_compaction_level_bytes_cmd(group1, "dynamic level compaction", "disable dynamic level compaction bytes", {"no_dynamic_cmpct", "no_dynamic_compaction"});


  args::Flag no_block_cache_cmd(group1, "block_cache", "Disable block cache", {"dis_blk_cache", "disable_block_cache"});
  args::Flag ribbon_filter_cmd(group1, "ribbon_filter", "Enable Ribbon filter", {"rf", "ribbon_filter"});
  args::Flag run_monkey_cmd(group1, "run_monkey", "Also run Monkey (both bottom-up and top-down)", {"monkey", "run_monkey"});
  args::ValueFlag<int> block_cache_capacity_cmd(group1, "block_cache_capacity", "The capacity (kilobytes) of block cache [def: 8 MB]", {"BCC", "block_cache_capacity"});
  args::ValueFlag<double> block_cache_high_priority_ratio_cmd(group1, "block_cache_high_priority_ratio", "The ratio of capacity reserved for high priority blocks in block cache [def: 1.0 ]", {"BCHPR", "block_cache_high_priority_ratio"});
  args::ValueFlag<int> experiment_runs_cmd(group1, "experiment_runs", "The number of experiments repeated each time [def: 1]", {'R', "run"});
//  args::ValueFlag<long> num_inserts_cmd(group1, "inserts", "The number of unique inserts to issue in the experiment [def: 0]", {'i', "inserts"});
  args::Flag clear_sys_page_cache_cmd(group4, "clear_sys_page_cache", "Clear system page cache before experiments", {"cc", "clear_cache"});
  args::Flag destroy_cmd(group4, "destroy_db", "Destroy and recreate the database", {"dd", "destroy_db"});
  args::Flag direct_reads_cmd(group4, "use_direct_reads", "Use direct reads", {"dr", "use_direct_reads"});
  args::Flag direct_writes_cmd(group4, "use_direct_writes", "Use direct writes", {"dw", "use_direct_writes"});
  args::Flag low_pri_cmd(group4, "low_pri", "write request is of lower priority if compaction is behind", {"lp", "low_priority"});
  args::ValueFlag<int> verbosity_cmd(group4, "verbosity", "The verbosity level of execution [0,1,2; def: 0]", {'V', "verbosity"});

  args::ValueFlag<std::string> path_cmd(group4, "path", "path for writing the DB and all the metadata files", {'p', "path"});
  args::ValueFlag<std::string> ingestion_wpath_cmd(group4, "wpath", "path for ingestion workload files", {"iwp", "ingestion-wpath"});
  args::ValueFlag<std::string> query_wpath_cmd(group4, "wpath", "path for query workload files", {"qwp", "query-wpath"});
  args::ValueFlag<std::string> query_stats_path_cmd(group4, "query_stats_path", "path for dumping query stats", {"qsp", "query-stats-path"});
  args::ValueFlag<int> num_levels_cmd(group1, "L", "The number of levels to fill up with data [def: -1]", {'L', "num_levels"});
  args::ValueFlag<std::string> running_stats_output_path_cmd(group4, "running_stats_path", "path for outputing the running statistics for each internal experiment", {"run-stats-op", "run-stats-output-path"});

  args::Flag ebf_cmd(group4, "elasticbf", "Also run ElasticBF (Li et al., ATC'19)", {"ebf", "elasticbf"});
  args::ValueFlag<double> ebf_unit_bpk_cmd(group4, "ebf_unit_bpk", "ElasticBF bits-per-key of one filter unit [def: = -b]", {"ebf_unit_bpk"});
  args::ValueFlag<int> ebf_units_cmd(group4, "ebf_units", "ElasticBF number of filter units per segment [def: 6]", {"ebf_units"});
  args::ValueFlag<long> ebf_seg_size_cmd(group4, "ebf_seg_size", "ElasticBF segment size in bytes [def: 4194304]", {"ebf_seg_size"});
  args::ValueFlag<long> ebf_lifetime_cmd(group4, "ebf_lifetime", "ElasticBF lifeTime of the expiring policy in #Gets [def: 10000]", {"ebf_lifetime"});
  args::Flag ebf_sync_load_cmd(group4, "ebf_sync_load", "ElasticBF: load units in the foreground instead of a background thread", {"ebf_sync_load"});
  args::Flag ebf_no_inherit_cmd(group4, "ebf_no_inherit", "ElasticBF: disable hotness inheritance", {"ebf_no_inherit"});
  args::Flag ebf_keep_bcc_cmd(group4, "ebf_keep_bcc", "ElasticBF: do not shrink the block cache by the filter-unit memory budget", {"ebf_keep_bcc"});
  args::Flag shamba_cmd(group4, "shamba", "Also run SHaMBa (Mun et al., ADMS'22)", {"shamba"});
  args::ValueFlag<int> shamba_modules_cmd(group4, "shamba_modules", "SHaMBa number of equal-sized filter modules per file [def: 2]", {"shamba_modules"});
  args::ValueFlag<std::string> shamba_skip_cmd(group4, "shamba_skip", "SHaMBa module skipping: none (SHaMBa-eq), P (may skip the modules after the first one) or F (may also skip the whole filter) [def: P]", {"shamba_skip"});
  args::ValueFlag<double> shamba_th1_cmd(group4, "shamba_th1", "SHaMBa utility threshold below which the whole filter is skipped [def: 0.01]", {"shamba_th1"});
  args::ValueFlag<double> shamba_th2_cmd(group4, "shamba_th2", "SHaMBa utility threshold below which the modules after the first one are skipped [def: 0.02]", {"shamba_th2"});
  args::Flag monkey_load_only_cmd(group4, "monkey_load_only", "Monkey's levels are sized from the keys of the load phase only, levels added later get 0", {"monkey_load_only"});
  args::ValueFlag<std::string> layout_entries_cmd(group4, "layout_entries", "Load each level directly instead of ingesting through compactions: comma-separated entries of each level, top (first non-empty level) to bottom (last level); the inserts of --iwp fill them from the last level up, and auto compactions are disabled [def: off]", {"layout_entries"});
  args::Flag keep_load_cache_cmd(group4, "keep_load_cache", "Start every query phase with the block cache left by loading, instead of an empty one", {"keep_load_cache"});
  args::Flag keep_dbs_cmd(group4, "keep_dbs", "Keep each method's database after its run instead of destroying it", {"keep_dbs"});
  args::Flag monkey_coverage_cmd(group4, "monkey_coverage", "Also run Monkey weighted by the part of the key space each level covers (with --monkey)", {"monkey_coverage"});
  args::Flag partitioned_cmd(group4, "partitioned", "Also run RocksDB with partitioned index and filters (rocksdb-partitioned)", {"partitioned"});
  args::Flag skip_mnemosyne_cmd(group4, "skip_mnemosyne", "Do not run Mnemosyne and Mnemosyne+", {"skip_mnemosyne"});
  args::ValueFlag<std::string> warmup_wpath_cmd(group4, "warmup_qwp", "Lookups that every method runs before its query phase, not measured", {"warmup_qwp"});
  args::Flag rebuild_filters_cmd(group4, "rebuild_filters", "Rewrite every level >= 1 in place before the query phase (after --warmup_qwp), so that every filter is rebuilt", {"rebuild_filters"});
  args::Flag only_monkey_cmd(group4, "only_monkey", "Only run Monkey, with the block cache from --bcc_meta_ratio and --bcc_meta_bytes", {"only_monkey"});
  args::Flag no_pin_cmd(group4, "no_pin", "Do not pin any index or filter block in the block cache", {"no_pin"});
  args::Flag no_compression_cmd(group4, "no_compression", "Store SST files uncompressed", {"no_compression"});
  args::ValueFlag<double> bcc_meta_ratio_cmd(group4, "bcc_meta_ratio", "Block cache = this ratio x index and filter size of RocksDB after ingestion, for every method (overrides --BCC) [def: 0, off]", {"bcc_meta_ratio"});
  args::ValueFlag<uint64_t> bcc_meta_bytes_cmd(group4, "bcc_meta_bytes", "Index and filter size (bytes) that --bcc_meta_ratio multiplies instead of the one of RocksDB [def: 0, measured]", {"bcc_meta_bytes"});
  args::ValueFlag<std::string> sst_dump_path_cmd(group4, "sst_dump_path", "sst_dump binary that measures the size that --bcc_meta_ratio multiplies [def: table properties of the open database]", {"sst_dump_path"});
  args::ValueFlag<uint32_t> ebf_seg_meta_bytes_cmd(group4, "ebf_seg_meta_bytes", "ElasticBF: also shrink the block cache by this many bytes per segment, for the segment metadata kept in memory [def: 0]", {"ebf_seg_meta_bytes"});
  args::Flag print_sst_stat_cmd(group4, "print_sst_stat", "print the stat of SST files", {"ps", "print_sst"});
  args::Flag dump_query_stats_cmd(group4, "dump_query_stats", "print the stats of queries", {"dqs", "dump_query_stats"});

  try {
      parser.ParseCLI(argc, argv);
  }
  catch (args::Help&) {
      running_stats_of << parser;
      exit(0);
      // return 0;
  }
  catch (args::ParseError& e) {
      std::cerr << e.what() << std::endl;
      std::cerr << parser;
      return 1;
  }
  catch (args::ValidationError& e) {
      std::cerr << e.what() << std::endl;
      std::cerr << parser;
      return 1;
  }


  _env->size_ratio = size_ratio_cmd ? args::get(size_ratio_cmd) : T_DEFAULT;
  _env->buffer_size_in_pages = buffer_size_in_pages_cmd ? args::get(buffer_size_in_pages_cmd) : BUFFER_SIZE_IN_PAGES_DEFAULT;
  _env->entries_per_page = entries_per_page_cmd ? args::get(entries_per_page_cmd) : ENTRIES_PER_PAGE_DEFAULT;
  _env->entry_size = entry_size_cmd ? args::get(entry_size_cmd) : ENTRY_SIZE_DEFAULT;
  _env->buffer_size = buffer_size_cmd ? args::get(buffer_size_cmd) : _env->buffer_size_in_pages * _env->entries_per_page * _env->entry_size;
  _env->file_to_memtable_size_ratio = file_to_memtable_size_ratio_cmd ? args::get(file_to_memtable_size_ratio_cmd) : FILE_TO_MEMTABLE_SIZE_RATIO_DEFAULT;
  _env->file_size = file_size_cmd ? args::get(file_size_cmd) : _env->file_to_memtable_size_ratio * _env-> buffer_size;
  _env->verbosity = verbosity_cmd ? args::get(verbosity_cmd) : VERBOSITY_DEFAULT;
  //num_lookup_threads = num_lookup_threads_cmd ? args::get(num_lookup_threads_cmd) : 1;
  _env->compaction_pri = compaction_pri_cmd ? args::get(compaction_pri_cmd) : COMPACTION_PRI_DEFAULT;
  _env->level_compaction_dynamic_level_bytes = no_dynamic_compaction_level_bytes_cmd ? false : true;  // default is true, i.e., enable dynamic level bytes
  _env->level0_file_num_compaction_trigger = level0_file_num_compaction_trigger_cmd ? args::get(level0_file_num_compaction_trigger_cmd) : L0_FILE_NUM_COMPACTION_TRIGGER_DEFAULT;
  _env->no_block_cache = no_block_cache_cmd ? true : false; // default is false, i.e., enable block cache
  _env->low_pri = low_pri_cmd ? true : false; // default is false, i.e., now low priority pool in block cache
  _env->block_cache_capacity = block_cache_capacity_cmd ? args::get(block_cache_capacity_cmd) : BLOCK_CACHE_CAPACITY_DEFAULT;
  _env->block_cache_high_priority_ratio = block_cache_high_priority_ratio_cmd ? args::get(block_cache_high_priority_ratio_cmd) : BLOCK_CACHE_HIGH_PRIORITY_RATIO_DEFAULT;
  _env->bits_per_key = bits_per_key_cmd ? args::get(bits_per_key_cmd) : FILTER_BPK_DEFAULT;
  _env->ribbon_filter = ribbon_filter_cmd ? true : false; // default is false, i.e., disable ribbon filter
  _env->run_monkey = run_monkey_cmd ? true : false; // default is false, i.e., do not run Monkey

  _env->experiment_runs = experiment_runs_cmd ? args::get(experiment_runs_cmd) : NUMBER_OF_RUNS_DEFAULT; 
//  _env->num_inserts = num_inserts_cmd ? args::get(num_inserts_cmd) : 0;
  _env->clear_sys_page_cache = clear_sys_page_cache_cmd ? true : false; // default is false, i.e., do not clear system page cache
  _env->destroy = destroy_cmd ? true : false; // default is false, i.e., do not destroy the database
  _env->use_direct_reads = direct_reads_cmd ? true : false; // default is false, i.e., do not use direct reads
  _env->use_direct_io_for_flush_and_compaction = direct_writes_cmd ? true : false;  // default is false, i.e., do not use direct writes
  _env->path = path_cmd ? args::get(path_cmd) : kDBPath; 
  _env->ingestion_wpath = ingestion_wpath_cmd ? args::get(ingestion_wpath_cmd) : ingestion_workloadPath;
  _env->query_wpath = query_wpath_cmd ? args::get(query_wpath_cmd) : query_workloadPath;
  _env->num_levels = num_levels_cmd ? args::get(num_levels_cmd) : LSM_NUM_LEVELS_DEFAULT;
  _env->print_sst_stat = print_sst_stat_cmd ? true : false; // default is false, i.e., do not print the stat of SST files
  _env->dump_query_stats = dump_query_stats_cmd ? true : false; // default is false, i.e., do not dump the stats of queries
  _env->dump_query_stats_filename = query_stats_path_cmd ? args::get(query_stats_path_cmd) : query_statsPath;
  _env->run_elasticbf = ebf_cmd ? true : false;
  _env->ebf_unit_bits_per_key = ebf_unit_bpk_cmd ? args::get(ebf_unit_bpk_cmd) : 0.0;
  _env->ebf_num_units = ebf_units_cmd ? args::get(ebf_units_cmd) : 6;
  _env->ebf_segment_size = ebf_seg_size_cmd ? args::get(ebf_seg_size_cmd) : (4l << 20);
  _env->ebf_life_time = ebf_lifetime_cmd ? args::get(ebf_lifetime_cmd) : 10000;
  _env->ebf_sync_load = ebf_sync_load_cmd ? true : false;
  _env->ebf_no_inheritance = ebf_no_inherit_cmd ? true : false;
  _env->ebf_keep_block_cache = ebf_keep_bcc_cmd ? true : false;
  _env->run_shamba = shamba_cmd ? true : false;
  _env->shamba_num_modules = shamba_modules_cmd ? args::get(shamba_modules_cmd) : 2;
  _env->shamba_skipping = shamba_skip_cmd ? args::get(shamba_skip_cmd) : "P";
  if (_env->shamba_skipping != "none" && _env->shamba_skipping != "P" && _env->shamba_skipping != "F") {
    std::cerr << "--shamba_skip must be none, P or F" << std::endl;
    return 1;
  }
  _env->no_pinning = no_pin_cmd ? true : false;
  _env->monkey_load_only = monkey_load_only_cmd ? true : false;
  _env->only_monkey = only_monkey_cmd ? true : false;
  _env->keep_load_cache = keep_load_cache_cmd ? true : false;
  _env->keep_dbs = keep_dbs_cmd ? true : false;
  _env->run_monkey_coverage = monkey_coverage_cmd ? true : false;
  _env->run_partitioned = partitioned_cmd ? true : false;
  _env->skip_mnemosyne = skip_mnemosyne_cmd ? true : false;
  _env->warmup_wpath = warmup_wpath_cmd ? args::get(warmup_wpath_cmd) : "";
  _env->rebuild_filters = rebuild_filters_cmd ? true : false;
  _env->layout_entries.clear();
  if (layout_entries_cmd) {
    std::stringstream ss(args::get(layout_entries_cmd));
    std::string item;
    while (std::getline(ss, item, ',')) {
      if (!item.empty()) _env->layout_entries.push_back(std::stoull(item));
    }
    if (_env->layout_entries.empty() || _env->layout_entries.size() + 1 > (size_t)_env->num_levels) {
      std::cerr << "--layout_entries needs 1 to " << _env->num_levels - 1 << " levels" << std::endl;
      return 1;
    }
  }
  _env->no_compression = no_compression_cmd ? true : false;
  _env->bcc_metadata_ratio = bcc_meta_ratio_cmd ? args::get(bcc_meta_ratio_cmd) : 0.0;
  _env->bcc_metadata_bytes = bcc_meta_bytes_cmd ? args::get(bcc_meta_bytes_cmd) : 0;
  _env->sst_dump_path = sst_dump_path_cmd ? args::get(sst_dump_path_cmd) : "";
  _env->ebf_seg_meta_bytes = ebf_seg_meta_bytes_cmd ? args::get(ebf_seg_meta_bytes_cmd) : 0;
  _env->shamba_util_threshold_1 = shamba_th1_cmd ? args::get(shamba_th1_cmd) : 0.01;
  _env->shamba_util_threshold_2 = shamba_th2_cmd ? args::get(shamba_th2_cmd) : 0.02;

  std::string output_path = running_stats_output_path_cmd ? args::get(running_stats_output_path_cmd) : "./output_stats.txt";
  running_stats_of.open(output_path.c_str());
  return 0;
}




