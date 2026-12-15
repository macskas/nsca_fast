#include "allowed_hosts.h"

#include <cstring>
#include <cstdlib>

extern "C" {
#include <netinet/in.h>
#include <arpa/inet.h>
}

bool allowed_hosts::parse(const std::string &list, std::string &error)
{
    std::vector<network_entry> parsed;
    size_t pos = 0;

    while (pos < list.size()) {
        size_t end = list.find_first_of(", \t", pos);
        if (end == std::string::npos)
            end = list.size();
        std::string token = list.substr(pos, end - pos);
        pos = end + 1;
        if (token.empty())
            continue;

        network_entry entry{};
        std::string address = token;
        int max_prefix;
        size_t slash = token.find('/');
        if (slash != std::string::npos)
            address = token.substr(0, slash);

        if (inet_pton(AF_INET, address.c_str(), entry.addr) == 1) {
            entry.family = AF_INET;
            max_prefix = 32;
        } else if (inet_pton(AF_INET6, address.c_str(), entry.addr) == 1) {
            entry.family = AF_INET6;
            max_prefix = 128;
        } else {
            error = "invalid address: " + token;
            return false;
        }

        entry.prefix = max_prefix;
        if (slash != std::string::npos) {
            std::string prefix = token.substr(slash + 1);
            char *prefix_end = nullptr;
            long value = strtol(prefix.c_str(), &prefix_end, 10);
            if (prefix.empty() || *prefix_end != '\0' || value < 0 || value > max_prefix) {
                error = "invalid prefix length: " + token;
                return false;
            }
            entry.prefix = (int)value;
        }
        parsed.push_back(entry);
    }

    this->entries.swap(parsed);
    return true;
}

bool allowed_hosts::empty() const
{
    return this->entries.empty();
}

bool allowed_hosts::matches(const network_entry &entry, int family, const uint8_t *addr)
{
    if (entry.family != family)
        return false;

    int full_bytes = entry.prefix / 8;
    int rest_bits = entry.prefix % 8;
    if (memcmp(entry.addr, addr, full_bytes) != 0)
        return false;
    if (rest_bits == 0)
        return true;

    uint8_t mask = (uint8_t)(0xff << (8 - rest_bits));
    return (entry.addr[full_bytes] & mask) == (addr[full_bytes] & mask);
}

bool allowed_hosts::is_allowed(const struct sockaddr *sa) const
{
    if (this->entries.empty())
        return true;

    int family;
    uint8_t addr[16];

    if (sa->sa_family == AF_INET) {
        family = AF_INET;
        memcpy(addr, &((const struct sockaddr_in *)sa)->sin_addr, 4);
    } else if (sa->sa_family == AF_INET6) {
        const struct in6_addr *a6 = &((const struct sockaddr_in6 *)sa)->sin6_addr;
        if (IN6_IS_ADDR_V4MAPPED(a6)) {
            family = AF_INET;
            memcpy(addr, &a6->s6_addr[12], 4);
        } else {
            family = AF_INET6;
            memcpy(addr, a6->s6_addr, 16);
        }
    } else {
        return false;
    }

    for (const auto &entry : this->entries) {
        if (matches(entry, family, addr))
            return true;
    }
    return false;
}
