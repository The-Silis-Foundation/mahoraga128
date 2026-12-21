__asm__(
".text\n"
".global " START "\n"
".type " START ",@function\n"
START ":\n"
"\tmov a0, sp\n"
"\tli a1, 0\n"
"\tcall " START "_c\n"
"\thalt\n"
);
