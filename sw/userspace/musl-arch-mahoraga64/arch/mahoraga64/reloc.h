#define LDSO_ARCH "mahoraga64"
#define TPOFF_K 0
#define REL_SYMBOLIC    1
#define REL_RELATIVE    2
#define REL_COPY        3
#define REL_DTPMOD      4
#define REL_DTPOFF      5
#define REL_TPOFF       6
#define CRTJMP(pc,sp) do { (void)(pc); (void)(sp); } while (0)
