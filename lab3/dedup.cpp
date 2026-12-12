#include <openssl/evp.h>   // функции OpenSSL для хэшей (EVP_...)

#include <filesystem>      
#include <fstream>         
#include <iostream>        
#include <map>             
#include <string>
#include <vector>

namespace fs = std::filesystem; 

std::string sha1_of_file(const fs::path& path) {
    std::ifstream in(path, std::ios::binary);
    if (!in) {
        return "";
    }

    EVP_MD_CTX* ctx = EVP_MD_CTX_new();  
    EVP_DigestInit_ex(ctx, EVP_sha1(), nullptr);

    std::vector<char> buf(64 * 1024);        
    while (in) {
        in.read(buf.data(), static_cast<std::streamsize>(buf.size()));
        std::streamsize n = in.gcount();
        if (n > 0) {
            EVP_DigestUpdate(ctx, buf.data(), static_cast<size_t>(n));
        }
    }

    if (in.bad()) {                    
        EVP_MD_CTX_free(ctx);
        return "";
    }

    unsigned char digest[EVP_MAX_MD_SIZE];  
    unsigned int len = 0;
    EVP_DigestFinal_ex(ctx, digest, &len);
    EVP_MD_CTX_free(ctx);               

    static const char* hex = "0123456789abcdef";
    std::string result;
    for (unsigned int i = 0; i < len; ++i) {
        result += hex[digest[i] >> 4];         
        result += hex[digest[i] & 0x0F];      
    }
    return result;
}

int main(int argc, char* argv[]) {
    if (argc != 2) {
        std::cerr << "Использование: " << argv[0] << " <каталог>\n";
        return 1;
    }

    fs::path root = argv[1];
    std::error_code ec;                        

    if (!fs::is_directory(root, ec)) {
        std::cerr << "Ошибка: \"" << root.string() << "\" не является каталогом\n";
        return 1;
    }

    std::vector<fs::path> files;
    try {
        for (const auto& entry : fs::recursive_directory_iterator(
                 root, fs::directory_options::skip_permission_denied)) {
            if (entry.is_symlink()) {
                continue;                       
            }
            if (entry.is_regular_file()) {
                files.push_back(entry.path());
            }
        }
    } catch (const fs::filesystem_error& e) {
        std::cerr << "Ошибка при обходе каталога: " << e.what() << "\n";
        return 1;
    }
    std::cout << "Найдено файлов: " << files.size() << "\n";

    std::map<std::string, std::vector<fs::path>> groups;
    for (const auto& p : files) {
        std::string h = sha1_of_file(p);
        if (h.empty()) {
            std::cerr << "Пропускаю (не удалось прочитать): " << p.string() << "\n";
            continue;
        }
        groups[h].push_back(p);
    }

    int replaced = 0;
    for (const auto& group : groups) {
        const std::vector<fs::path>& paths = group.second;
        if (paths.size() < 2) {
            continue;                          
        }

        const fs::path& keep = paths[0];   
        for (size_t i = 1; i < paths.size(); ++i) {
            const fs::path& dup = paths[i];

            if (fs::equivalent(keep, dup, ec)) {
                continue;
            }

            fs::path tmp = dup;
            tmp += ".hardlink_tmp";

            fs::create_hard_link(keep, tmp, ec);
            if (ec) {
                std::cerr << "Не удалось создать ссылку для " << dup.string()
                          << ": " << ec.message() << "\n";
                continue;
            }

            fs::rename(tmp, dup, ec);
            if (ec) {
                std::cerr << "Не удалось заменить " << dup.string()
                          << ": " << ec.message() << "\n";
                fs::remove(tmp, ec);         
                continue;
            }

            std::cout << dup.string() << "  ->  " << keep.string() << "\n";
            ++replaced;
        }
    }

    std::cout << "Заменено дубликатов жёсткими ссылками: " << replaced << "\n";
    return 0;
}
