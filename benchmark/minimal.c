/* Size control: line-oriented ping response; not a full MCP server. */
#include <stdio.h>
#include <string.h>
int main(void) { char line[65536]; while (fgets(line,sizeof line,stdin)) { if (strstr(line,"\"ping\"")) puts("{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{}}"); } }
