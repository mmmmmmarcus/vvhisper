// Measurement only: first conversion for each stdin spelling, from compiled data.
#include "rime_api.h"
#include <cstdio>
#include <iostream>
#include <string>
int main(int argc, char **argv) {
    if (argc != 4) return 2;
    RIME_STRUCT(RimeTraits, traits);
    traits.shared_data_dir = argv[1];
    traits.user_data_dir = argv[2];
    traits.app_name = "rime.vvhisper";
    traits.min_log_level = 3;
    traits.log_dir = "";
    RimeApi *api = rime_get_api();
    api->setup(&traits);
    api->initialize(&traits);
    RimeSessionId session = api->create_session();
    if (!session || !api->select_schema(session, argv[3])) return 1;
    for (std::string line; std::getline(std::cin, line);) {
        api->clear_composition(session);
        for (unsigned char key : line) api->process_key(session, key, 0);
        RIME_STRUCT(RimeContext, context);
        std::string first;
        if (api->get_context(session, &context)) {
            if (context.commit_text_preview) first = context.commit_text_preview;
            api->free_context(&context);
        }
        printf("%s\t%s\n", line.c_str(), first.c_str());
    }
    api->destroy_session(session);
    api->finalize();
    return 0;
}
