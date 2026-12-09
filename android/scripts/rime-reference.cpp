// Build-time parity fixtures from the exact library linked by iOS.
#include <rime_api.h>
#include <iostream>
#include <string>
int main(int argc,char**argv) {
 if(argc!=3) return 2;
 auto api=rime_get_api(); RIME_STRUCT(RimeTraits,traits);
 traits.shared_data_dir=argv[1]; traits.user_data_dir=argv[2]; traits.min_log_level=3;
 api->setup(&traits); api->initialize(&traits);
 auto session=api->create_session(); if(!session || !api->select_schema(session,"vvhisper_pinyin")) return 3;
 for(std::string input;std::getline(std::cin,input);) {
  api->clear_composition(session); for(unsigned char c:input) api->process_key(session,c,0);
  std::cout<<input;
  RimeCandidateListIterator it{};
  if(api->candidate_list_from_index(session,&it,0)) {
   for(int i=0;i<8 && api->candidate_list_next(&it);i++) std::cout<<"\t"<<it.candidate.text;
   api->candidate_list_end(&it);
  }
  std::cout<<"\n";
 }
 api->destroy_session(session); api->finalize();
}
