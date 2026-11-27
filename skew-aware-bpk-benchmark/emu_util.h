#ifndef EMU_UTIL_H_
#define EMU_UTIL_H_

#include <iostream>
#include <vector>
#include <string>
#include <fstream>
#include <sstream>
#include <thread>
#include <cstdio>
#include "sys/times.h"
#include "rocksdb/db.h"
#include "rocksdb/env.h"
#include "rocksdb/convenience.h"
#include "db/db_impl/db_impl.h"
#include "util/cast_util.h"
#include "emu_environment.h"
#include "workload_stats.h"
#include "aux_time.h"


using namespace rocksdb;


// RocksDB-related helper functions

// Close DB in a way of detecting errors
// followed by deleting the database object when examined to determine if there were any errors. 
// Regardless of errors, it will release all resources and is irreversible.
// Flush the memtable before close 
Status CloseDB(DB *&db, const FlushOptions &flush_op);

// Reopen DB with configured options and a consistent dbptr
// use DB::Close()
Status ReopenDB(DB *&db, const Options &op, const FlushOptions &flush_op);

bool CompactionMayAllComplete(DB *db);
bool FlushMemTableMayAllComplete(DB *db); 
Status BackgroundJobMayAllCompelte(DB *&db);

void resetPointReadsStats(DB* db);

double getCurrentAverageBitsPerKey(DB* db, const Options *op);
void collectDbStats(DB* db, DbStats *stats, bool print_point_read_stats = false, uint64_t start_global_point_read_number=0, double learning_rate=1.0, bool estimate_flag=false);
Status createNewSstFile(const std::string filename_to_read, const std::string filename_to_write, const Options *op,
  EnvOptions *env_op, const ReadOptions *read_op);
Status createDbWithMonkeyPlus(const EmuEnv* _env, DB* db, DB* db_monkey,  Options *op, BlockBasedTableOptions *table_op, const WriteOptions *write_op,
  ReadOptions *read_op, const FlushOptions *flush_op, EnvOptions *env_op, const DbStats & db_stats, ofstream &of);
Status createDbWithMonkey(const EmuEnv* _env, DB* db, DB* db_monkey,  Options *op, BlockBasedTableOptions *table_op, const WriteOptions *write_op,
  ReadOptions *read_op, const FlushOptions *flush_op, EnvOptions *env_op, const DbStats & db_stats, ofstream &of);
Status createDbWithOptBpk(const EmuEnv* _env, DB* db, DB* db_optimal,Options *op, BlockBasedTableOptions *table_op, const WriteOptions *write_op,
  ReadOptions *read_op, const FlushOptions *flush_op, EnvOptions *env_op, const DbStats & db_stats, ofstream &of);

void getNaiveMonkeyBitsPerKey(size_t num_ingestion, size_t num_entries_per_table, double size_ratio, size_t max_files_in_L0,
		double overall_bits_per_key, std::vector<double>* naive_monkey_bits_per_key_list, bool dynamic_cmpct, bool optimize_L0_files, ofstream & of);

// Other helper functions
void printBFBitsPerKey(DB *db, ofstream &of);
// ElasticBF helpers
void configElasticBF(const EmuEnv* _env, BlockBasedTableOptions* table_op);
void printElasticBFStats(const Options& op, ofstream &of);
uint64_t getElasticBFBudgetBytes(const Options& op);
uint64_t getElasticBFNumSegments(const Options& op);
// SHaMBa helper
void configShamba(const EmuEnv* _env, Options* op, BlockBasedTableOptions* table_op);
// filter miss and false positive helpers
uint64_t getIndexAndFilterSize(DB* db);
// Same size as measured by the sst_dump binary from the SST files of db_path; 0 on failure.
uint64_t getIndexAndFilterSizeBySstDump(const std::string& sst_dump_path, const std::string& db_path);
// Monkey: levels that the load phase did not populate get 0 bits-per-key
// Monkey's optimal bits-per-key with the levels sized from the keys of the load phase
void getMonkeyBitsPerKeyOfLoadPhase(size_t num_entries, size_t num_entries_per_table, double size_ratio, size_t max_files_in_L0,
    double overall_bits_per_key, std::vector<double>* bpk_list, bool dynamic_cmpct, ofstream &of);
void zeroMonkeyBitsPerKeyOfNewLevels(DB* db, bool dynamic_cmpct, std::vector<double>* bpk_list, ofstream &of);
// Monkey's optimal bits-per-key for the given entries of each level (index = level, L0 gets
// overall_bits_per_key and no share of the budget); prints the levels with label
void solveMonkeyBitsPerKey(const std::vector<double>& level_entries, double overall_bits_per_key,
    std::vector<double>* bpk_list, const std::string& label, ofstream &of);
// Key span experiment: the levels that --layout_entries fills, the last level at the bottom
std::vector<int> layoutLevels(const EmuEnv* _env);
// Puts the inserts of wd in the levels of --layout_entries directly, from the last level up:
// for each level, the next inserts go to L0 and CompactFiles moves them to that level.
// Needs auto compactions disabled. Returns a non-OK status on failure.
Status loadLevelLayout(DB* db, const EmuEnv* _env, const Options& op, const WriteOptions& write_op,
    const FlushOptions& flush_op, const WorkloadDescriptor* wd, ofstream &of);
// Ingests wd: loadLevelLayout with --layout_entries, runWorkload otherwise. Exits on failure.
void ingestWorkload(DB* db, const EmuEnv* _env, Options *op, const BlockBasedTableOptions *table_op,
    const WriteOptions *write_op, const ReadOptions *read_op, const FlushOptions *flush_op,
    EnvOptions* env_op, const WorkloadDescriptor *wd, QueryTracker *query_track, ofstream &of);
// Key span of every non-empty level, as a fraction of the key space of the workload
// generator (keys of [0-9A-Za-z], ordered by their first characters):
//   "level span (<name>): L<i>=<entries>:<min>:<max>:<covered> ..." where covered is the
//   sum of the key ranges of the files of the level
void printLevelSpans(DB* db, const std::string& name, ofstream &of, const std::string& label = "level span");
// E&A paper additions
// part of the key space covered by the files of every level (index = level), in [0, 1]
std::vector<double> levelCoverage(DB* db);
// entries of every level (index = level)
std::vector<double> levelEntries(DB* db);
// bits-per-key of the filters of every level, from the table properties: "level bpk (<name>): L3=25.6 ..."
void printLevelBitsPerKey(DB* db, const std::string& name, ofstream &of);
// Monkey's optimum when a lookup probes level i with probability weights[i] (Monkey: all 1)
void solveWeightedMonkeyBitsPerKey(const std::vector<double>& level_entries, const std::vector<double>& weights,
    double overall_bits_per_key, std::vector<double>* bpk_list, const std::string& label, ofstream &of);
// rewrites every level >= 1 into itself with CompactFiles, so that every filter is rebuilt with the
// current options (auto compactions are paused meanwhile)
Status rewriteLevelsInPlace(DB* db, const Options& op, ofstream &of, const std::string& name);
// block cache content by role and the live index and filter bytes: "cache at query start (<name>): ..."
void printCacheContent(DB* db, const std::string& name, ofstream &of, const std::string& label);

// block cache misses of the query phase, read from RocksDB's LOG
struct RocksDBLogMisses {
  uint64_t data;
  uint64_t index;
  uint64_t filter;
};
RocksDBLogMisses readMissesFromRocksDBLog(DB* db, const std::string& name, ofstream &of);
void printFilterStats(DB* db, const std::string& name, const QueryTracker* track,
                      const RocksDBLogMisses& log_misses, uint64_t extra_filter_misses, ofstream &of);
// block cache miss (data, index, filter) and metadata helper
void printCacheStats(DB* db, const std::string& name, const QueryTracker* track,
                     const RocksDBLogMisses& log_misses, uint64_t extra_filter_misses, ofstream &of);
// reads the misses from RocksDB's LOG, then prints the two lines above
void printMissStats(DB* db, const std::string& name, const QueryTracker* track,
                    uint64_t extra_filter_misses, ofstream &of);

void printEmulationOutput(const EmuEnv* _env, const QueryTracker *track, ofstream & of, uint16_t n = 1);

void configOptions(EmuEnv* _env, Options *op, BlockBasedTableOptions *table_op, WriteOptions *write_op, ReadOptions *read_op, FlushOptions *flush_op);

void populateQueryTracker(QueryTracker *track, DB *_db, const BlockBasedTableOptions& table_options, EmuEnv* _env, ofstream &of);

void db_point_lookup(DB* _db, const ReadOptions *read_op, const std::string key, const int verbosity, QueryTracker *query_track,
		ofstream & of);

uint64_t GetTotalUsedDataBlocks(uint32_t num_levels, int verbosity, ofstream & of);

void dump_query_stats(const DbStats & db_stats, const std::string & path);

void print_point_read_stats_distance_collector(std::vector<SimilarityResult >* point_reads_statistics_distance_collector);

void write_collected_throughput(std::vector<vector<std::pair<double, double>> > collected_throughputs, std::vector<std::string> names, std::string throughput_path, std::string bpk_path, uint32_t interval);

int runWorkload(DB* _db, const EmuEnv* _env, Options *op,
                const BlockBasedTableOptions *table_op, const WriteOptions *write_op, 
                const ReadOptions *read_op, const FlushOptions *flush_op, EnvOptions* env_op, 
                const WorkloadDescriptor *wd, QueryTracker *query_track,
		ofstream & of,
                std::vector<std::pair<double, double> >* throughput_collector = nullptr,
                std::vector<SimilarityResult >* point_reads_statistics_distance_collector = nullptr);   // run_workload internal

// utilities for cpu usage measuring COPIED FROM "https://stackoverflow.com/questions/63166/how-to-determine-cpu-and-memory-consumption-from-inside-a-process"
struct CpuUsage {
    double user_time_pct;
    double sys_time_pct;
};
static clock_t lastCPU, lastSysCPU, lastUserCPU;
void cpuUsageInit();
CpuUsage getCurrentCpuUsage();

std::vector<std::string> StringSplit(std::string &str, char delim);


// Print progress bar during workload execution
// total : total number of queries
// current : number of queries finished
inline void showProgress(const uint64_t &total, const uint64_t &current) {
    int barWidth = 50;
    // Calculate progress percentage
    float progress = std::min(current*1.0/ total, 1.0); 

    // Determine how many blocks to display
    int pos = static_cast<int>(barWidth * progress);

    // Create the progress bar string
    std::string bar;
    bar.reserve(barWidth + 10); // Reserve space for efficiency

    bar += "[";
    for (int i = 0; i < barWidth; ++i) {
	if (i < pos) {
		bar += "=";
	} else if (i == pos) {
		bar += ">";
	} else {
		bar += " ";
	}
    }
    bar += "]";

    // Calculate percentage
    int percent = static_cast<int>(progress * 100.0);

    // Output the progress bar
    std::cout << "\r" << bar << " " << percent << "% (" << current << "/" << total << ")";
    std::cout.flush(); // Ensure it's displayed immediately

    // If complete, add a newline
    if (current >= total) std::cout << std::endl;
}

// Hardcode command to clear system cache 
// May need password to get root access.
inline void clearPageCache() {
  system("sudo sh -c 'echo 3 >/proc/sys/vm/drop_caches'");
	// sync();
	// std::ofstream ofs("/proc/sys/vm/drop_caches");
	// ofs << "3" << std::endl;
}

// Sleep program for millionseconds
inline void sleep_for_ms(uint32_t ms) {
  std::this_thread::sleep_for(std::chrono::milliseconds(ms));
}

#endif /*EMU_UTIL_H_*/
