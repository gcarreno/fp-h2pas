#define CURRENT_FEATURES_H
#define API_PUBLIC
#define FOO 42
#define NAME "alice"
#define FLAG_A (1 << 0)
#define FLAG_B (1 << 1)
#define CLITERAL(type) (type)
#define BRAND_COLOR CLITERAL(Color){ 10, 20, 30, 255 }
#define PRIMARY_BUTTON BUTTON_LEFT
#define ADD(a,b) ((a)+(b))

typedef int MyInt;
typedef const char *NamePtr;
typedef int *IntPtr;

typedef struct Opaque Opaque;

struct Opaque;

typedef struct {
    unsigned char r;
    unsigned char g;
    unsigned char b;
    unsigned char a;
} Color;

typedef struct {
    int x;
    int y;
} Point;

typedef struct {
    float values[4];
    int type;
} KeywordArrayHolder;

typedef enum Button {
    BUTTON_LEFT = 1,
    BUTTON_RIGHT = 5,
    BUTTON_MIDDLE
} Button;

typedef void (*OnValueChanged)(int value, const char *name);

int add(int a, int b);
int sum_ints(MyInt left, MyInt right);
void configure_holder(KeywordArrayHolder *holder, int type);
void install_callback(OnValueChanged callback, Opaque **context);
