#ifndef NSCA_ALLOWED_HOSTS_H
#define NSCA_ALLOWED_HOSTS_H

#include <string>
#include <vector>
#include <cstdint>

extern "C" {
#include <sys/socket.h>
}

class allowed_hosts {
private:
    struct network_entry {
        int     family;
        uint8_t addr[16];
        int     prefix;
    };
    std::vector<network_entry> entries;

    static bool matches(const network_entry &entry, int family, const uint8_t *addr);

public:
    bool parse(const std::string &list, std::string &error);
    bool empty() const;
    bool is_allowed(const struct sockaddr *sa) const;
};

#endif //NSCA_ALLOWED_HOSTS_H
