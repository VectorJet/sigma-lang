/* calls a Sigma shared library built with sigc --shared */
long twice(long);
long tri(long);
int main(void) { return twice(21) == 42 && tri(10) == 55 ? 0 : 1; }
