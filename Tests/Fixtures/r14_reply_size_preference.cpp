#include "lumiere_reply_reading.hpp"
#include <cstdio>
#include <initializer_list>
using namespace lumiere_reply_reading;
int main(){
 if(textSizeDIP(0)!=20.25f||textSizeDIP(1)!=25.65f||textSizeDIP(2)!=31.05f||textSizeDIP(3)!=17.50f||textSizeDIP(4)!=15.0f)return 1;
 if(validTextSize(-1)||validTextSize(5)||textSizeDIP(-1)!=20.25f||textSizeDIP(42)!=20.25f)return 2;
 float prev=0;
 for(int row=0;row<5;row++){int choice=sizeFromRow(row);if(!validTextSize(choice)||rowFromSize(choice)!=row||textSizeDIP(choice)<=prev)return 3;prev=textSizeDIP(choice);}
 int pass=0;for(unsigned dpi:{96u,120u,144u,192u})for(auto area:{Rect{0,0,1920,1032},Rect{-1600,0,0,900},Rect{0,0,480,500}}){
  auto layout=bounds(area,dpi);if(!layout.visible())return 4;
  for(int mode=0;mode<5;mode++){if(textSizeDIP(mode)*dpi/96.0f<=0)return 5;++pass;}}
 printf("SIZE_LAYOUT_PASS %d\n",pass);
}
