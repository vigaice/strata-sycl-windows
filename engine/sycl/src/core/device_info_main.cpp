// strata-device —— Windows SYCL 组件自带的显卡枚举程序。
//
// CUDA/HIP 构建里有 device_main.cpp 打印人和模型用的计划；Windows 上的 Intel 组件没有这一步，
// 客户端 setup_windows.py::devices() 直接读本程序的标准输出，格式是：
//   {"devices":[{"index":0,"name":"...","memory_bytes":N,"integrated":false,
//                "vendor_id":32902,"device_id":57867,"pci_address":"0000:03:00.0",
//                "uuid":"...","usm_host":true,"usm_device":true,"alchemist":false}]}
// 缺键、显存不是正整数、USM 为 false 都会被安装流程拒绝，所以字段和顺序保持固定。
//
// --list-devices  每行一张卡，序号与 ONEAPI_DEVICE_SELECTOR 一致；
// --selftest      在首卡上分配 host/device USM，来回拷贝一个整数，验证运行库可用。
#include <sycl/sycl.hpp>

#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>
#include <utility>
#include <vector>

namespace {

// 显卡名称是驱动文本，可能带引号或反斜杠，输出 JSON 时必须转义。
std::string json_string(const std::string& s) {
    std::string out;
    out.reserve(s.size() + 2);
    out.push_back('"');
    for (const char c : s) {
        switch (c) {
            case '"': out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\n': out += "\\n"; break;
            case '\r': out += "\\r"; break;
            case '\t': out += "\\t"; break;
            default:
                if (static_cast<unsigned char>(c) < 0x20) {
                    char buf[8];
                    std::snprintf(buf, sizeof(buf), "\\u%04x", static_cast<unsigned>(static_cast<unsigned char>(c)));
                    out += buf;
                } else {
                    out.push_back(c);
                }
        }
    }
    out.push_back('"');
    return out;
}

struct Card {
    unsigned index = 0;
    std::string name;
    std::uint64_t memory_bytes = 0;
    bool integrated = false;
    unsigned vendor_id = 0;
    unsigned device_id = 0;
    std::string pci_address;
    std::string uuid;
    bool usm_host = false;
    bool usm_device = false;
    bool alchemist = false;
};

// Alchemist（DG2）的 PCI 设备号：桌面 0x5690-0x56C1，移动 0x4F80-0x4F9F。
// setup.py 只对这一代设置 IGC_EnableDPEmulation 与 OverrideDefaultFP64Settings。
bool is_alchemist(unsigned id) {
    return (id >= 0x5690 && id <= 0x56C1) || (id >= 0x4F80 && id <= 0x4F9F);
}

// 逐项查询：某个 Intel 扩展键取不到时，其他字段仍要能组成一份可读的显卡表。
template <typename Fn>
auto ask(Fn fn) noexcept -> decltype(fn()) {
    try {
        return fn();
    } catch (...) {
        return decltype(fn()){};
    }
}

Card describe(const sycl::device& d, unsigned index) {
    Card c;
    c.index = index;
    c.name = ask([&] { return d.get_info<sycl::info::device::name>(); });
    c.memory_bytes = ask([&] { return static_cast<std::uint64_t>(d.get_info<sycl::info::device::global_mem_size>()); });
    c.integrated = ask([&] { return static_cast<bool>(d.get_info<sycl::info::device::host_unified_memory>()); });
    c.usm_host = ask([&] { return static_cast<bool>(d.get_info<sycl::info::device::usm_host_allocations>()); });
    c.usm_device = ask([&] { return static_cast<bool>(d.get_info<sycl::info::device::usm_device_allocations>()); });
    c.vendor_id = ask([&] { return static_cast<unsigned>(d.get_info<sycl::info::device::vendor_id>()); });
    namespace iinfo = sycl::ext::intel::info::device;
    c.device_id = ask([&] { return static_cast<unsigned>(d.get_info<iinfo::device_id>()); });
    c.alchemist = is_alchemist(c.device_id);
    c.pci_address = ask([&] { return d.get_info<iinfo::pci_address>(); });
    const auto uuid = ask([&] { return d.get_info<iinfo::uuid>(); });
    static const char* hex = "0123456789abcdef";
    for (const unsigned char b : uuid) {
        c.uuid.push_back(hex[b >> 4]);
        c.uuid.push_back(hex[b & 0xf]);
    }
    return c;
}

// 本机同时装了 ur_adapter_level_zero.dll 与 ur_adapter_level_zero_v2.dll，
// sycl::device::get_devices() 会把同一张 B580 列两次。取第一个有 GPU 的平台，
// 这样序号也正好是 ONEAPI_DEVICE_SELECTOR=level_zero:N 的 N。
std::vector<sycl::device> gpu_devices() {
    std::vector<sycl::device> out;
    try {
        for (const sycl::platform& p : sycl::platform::get_platforms()) {
            auto devs = p.get_devices(sycl::info::device_type::gpu);
            if (!devs.empty()) {
                out = std::move(devs);
                break;
            }
        }
    } catch (...) {
        out.clear();
    }
    if (!out.empty()) return out;
    try {
        for (const sycl::device& d : sycl::device::get_devices(sycl::info::device_type::gpu)) out.push_back(d);
    } catch (...) {
        // 没有 Level Zero 运行库时返回空表，不让安装流程崩溃。
    }
    return out;
}

// 按 UUID 去重（UUID 全零时退回 PCI 地址与名称），并重新编号。
std::vector<Card> unique_cards(std::vector<Card> cards) {
    std::vector<Card> out;
    std::vector<std::string> seen;
    for (Card& c : cards) {
        const std::string key = c.uuid.find_first_not_of('0') != std::string::npos
                                    ? c.uuid
                                    : (c.pci_address.empty() ? c.name : c.pci_address + "|" + c.name);
        bool duplicate = false;
        for (const std::string& s : seen) duplicate = duplicate || s == key;
        if (duplicate) continue;
        seen.push_back(key);
        c.index = static_cast<unsigned>(out.size());
        out.push_back(std::move(c));
    }
    return out;
}

bool selftest() {
    const auto gpus = gpu_devices();
    if (gpus.empty()) {
        std::fprintf(stderr, "strata-device: 运行库未找到 GPU\n");
        return false;
    }
    try {
        sycl::queue q(gpus.front(), sycl::property::queue::in_order());
        int* host = sycl::malloc_host<int>(1, q);
        int* device = sycl::malloc_device<int>(1, q);
        if (host == nullptr || device == nullptr) {
            std::fprintf(stderr, "strata-device: USM 分配失败 (host %p, device %p)\n", static_cast<void*>(host),
                         static_cast<void*>(device));
            if (host) sycl::free(host, q);
            if (device) sycl::free(device, q);
            return false;
        }
        *host = 41;
        q.memcpy(device, host, sizeof(int)).wait_and_throw();
        q.single_task([device] { *device += 1; }).wait_and_throw();
        q.memcpy(host, device, sizeof(int)).wait_and_throw();
        const bool ok = *host == 42;
        sycl::free(host, q);
        sycl::free(device, q);
        if (!ok) std::fprintf(stderr, "strata-device: 回读值 %d，期望 42\n", *host);
        return ok;
    } catch (const std::exception& e) {
        std::fprintf(stderr, "strata-device: %s\n", e.what());
        return false;
    }
}

void usage() {
    std::printf("用法: strata-device [--list-devices] [--selftest] [--help]\n"
                "  (无参数)        输出客户端读取的显卡 JSON 表\n"
                "  --list-devices  每行一张卡，序号与 ONEAPI_DEVICE_SELECTOR 一致\n"
                "  --selftest      在首卡上分配 USM，往返一个整数后释放\n");
}

}  // namespace

int main(int argc, char** argv) {
    bool list = false;
    bool do_selftest = false;
    for (int i = 1; i < argc; ++i) {
        if (std::strcmp(argv[i], "--list-devices") == 0) list = true;
        else if (std::strcmp(argv[i], "--selftest") == 0) do_selftest = true;
        else if (std::strcmp(argv[i], "--help") == 0 || std::strcmp(argv[i], "-h") == 0) {
            usage();
            return 0;
        } else {
            std::fprintf(stderr, "未知参数: %s\n", argv[i]);
            usage();
            return 2;
        }
    }
    if (do_selftest) {
        if (!selftest()) return 1;
        std::printf("strata-device selftest OK\n");
        return 0;
    }

    const auto gpus = gpu_devices();
    std::vector<Card> cards;
    cards.reserve(gpus.size());
    for (std::size_t i = 0; i < gpus.size(); ++i) cards.push_back(describe(gpus[i], static_cast<unsigned>(i)));
    cards = unique_cards(std::move(cards));

    if (list) {
        if (cards.empty()) std::printf("(无 GPU 设备)\n");
        for (const Card& c : cards) {
            std::printf("device %u: %s\n", c.index, c.name.c_str());
            std::printf("  %.3f GiB (%llu B), integrated %s, vendor 0x%04x, device 0x%04x, %s%s\n",
                        static_cast<double>(c.memory_bytes) / (1024.0 * 1024 * 1024),
                        static_cast<unsigned long long>(c.memory_bytes), c.integrated ? "yes" : "no", c.vendor_id,
                        c.device_id, c.pci_address.c_str(), c.alchemist ? ", alchemist" : "");
        }
        return 0;
    }

    std::printf("{\"devices\":[");
    for (std::size_t i = 0; i < cards.size(); ++i) {
        const Card& c = cards[i];
        if (i != 0) std::printf(",");
        std::printf("{\"index\":%u,\"name\":%s,\"memory_bytes\":%llu,\"integrated\":%s,\"vendor_id\":%u,"
                    "\"device_id\":%u,\"pci_address\":%s,\"uuid\":%s,\"usm_host\":%s,\"usm_device\":%s,"
                    "\"alchemist\":%s}",
                    c.index, json_string(c.name).c_str(), static_cast<unsigned long long>(c.memory_bytes),
                    c.integrated ? "true" : "false", c.vendor_id, c.device_id, json_string(c.pci_address).c_str(),
                    json_string(c.uuid).c_str(), c.usm_host ? "true" : "false", c.usm_device ? "true" : "false",
                    c.alchemist ? "true" : "false");
    }
    std::printf("]}\n");
    std::fflush(stdout);
    return 0;
}
