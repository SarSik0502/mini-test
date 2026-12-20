#pragma once

#include <atomic>
#include <sstream>
#include <string>

struct Metrics {
    std::atomic_uint64_t requests{}, errors{}, denied{}, duration_us{}, accepted{}, graded{}, slow{};
    std::atomic_uint64_t hits{}, misses{}, bypasses{};

    std::string Export() const {
        std::ostringstream stream;
        stream << "quiz_http_requests_total " << requests << '\n'
               << "quiz_http_errors_total " << errors << '\n'
               << "quiz_access_denied_total " << denied << '\n'
               << "quiz_http_duration_seconds_sum " << duration_us / 1e6 << '\n'
               << "quiz_attempts_accepted_total " << accepted << '\n'
               << "quiz_attempts_graded_total " << graded << '\n'
               << "quiz_attempts_over_30s_total " << slow << '\n'
               << "quiz_cache_total{result=\"hit\"} " << hits << '\n'
               << "quiz_cache_total{result=\"miss\"} " << misses << '\n'
               << "quiz_cache_total{result=\"bypass\"} " << bypasses << '\n';
        return stream.str();
    }
};
