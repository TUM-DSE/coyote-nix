/* Minimal MMIO and task-queue boundary for the extracted vendor function. */
static XIpiPsu instance;
static u32 pending, mask, written, writes, calls[8], count;

XIpiPsu *XPlmi_GetIpiInstance(void) { return &instance; }
u32 Xil_In32(u32 address) {
    if (address == IPI_PMC_ISR) return pending;
    if (address == IPI_PMC_IMR) return mask;
    abort();
}
void XPlmi_Out32(u32 address, u32 value) {
    if (address != IPI_PMC_IDR) abort();
    written = value;
    writes++;
    mask |= value;
}
u32 XPlmi_GetIpiIntrId(u32 index) { return 0x20000U | index; }
void XPlmi_GicIntrAddTask(u32 id) {
    if (count == 8U) abort();
    calls[count++] = id;
}

int main(int argc, char **argv) {
    u32 expected[8], expected_count = 0U, intr = XPLMI_IPI_INTR_ID;
    u32 old_mask, expected_writes = 1U;
    if (argc != 2) abort();
    /* Deliberately not sorted: table index must not become source/buffer ID. */
    instance.Config.TargetList[0] = (XIpiPsu_Target){0x80U, 7U};
    instance.Config.TargetList[1] = (XIpiPsu_Target){2U, 1U};
    instance.Config.TargetList[2] = (XIpiPsu_Target){0x100U, 8U};
    instance.Config.TargetList[3] = (XIpiPsu_Target){1U, 0U};
    instance.Config.TargetCount = 4U;
    if (!strcmp(argv[1], "sparse")) {
        pending = 0x80U; mask = 0x27cU;
        expected[expected_count++] = XPlmi_GetIpiIntrId(7U);
    } else if (!strcmp(argv[1], "masked")) {
        pending = 0x80U; mask = 0x2fcU;
    } else if (!strcmp(argv[1], "low")) {
        pending = 3U;
        expected[expected_count++] = XPlmi_GetIpiIntrId(0U);
        expected[expected_count++] = XPlmi_GetIpiIntrId(1U);
    } else if (!strcmp(argv[1], "simultaneous")) {
        pending = 0x183U;
        expected[expected_count++] = XPlmi_GetIpiIntrId(0U);
        expected[expected_count++] = XPlmi_GetIpiIntrId(1U);
        expected[expected_count++] = XPlmi_GetIpiIntrId(7U);
        expected[expected_count++] = XPlmi_GetIpiIntrId(8U);
    } else if (!strcmp(argv[1], "mixed")) {
        pending = 0x183U; mask = 0x102U;
        expected[expected_count++] = XPlmi_GetIpiIntrId(0U);
        expected[expected_count++] = XPlmi_GetIpiIntrId(7U);
    } else if (!strcmp(argv[1], "unknown")) {
        pending = 0x400U; mask = 2U;
    } else if (!strcmp(argv[1], "idle")) {
        mask = 0x2fcU;
    } else if (!strcmp(argv[1], "non-ipi")) {
        intr = 11U; expected_writes = 0U;
        expected[expected_count++] = intr | XPLMI_IOMODULE_PMC_GIC_IRQ;
    } else if (!strcmp(argv[1], "buffer-index")) {
        instance.Config.TargetList[3].BufferIndex = 6U;
        pending = 1U;
        expected[expected_count++] = XPlmi_GetIpiIntrId(6U);
    } else abort();
    old_mask = mask;
    XPlmi_GicAddTask(intr);
    if (writes != expected_writes || written != pending ||
        mask != (old_mask | pending)) {
        fprintf(stderr, "incorrect normal one-shot mask behavior\n");
        return 2;
    }
    if (count != expected_count) {
        fprintf(stderr, "callbacks=%u expected=%u; IDR=0x%x IMR=0x%x\n",
                count, expected_count, written, mask);
        return 1;
    }
    /* Compare a multiset, not incidental target enumeration priority. */
    for (u32 i = 0; i < expected_count; ++i) {
        u32 matches = 0;
        for (u32 j = 0; j < count; ++j) matches += calls[j] == expected[i];
        if (matches != 1U) {
            fprintf(stderr, "callback 0x%x count=%u expected=1\n", expected[i], matches);
            return 1;
        }
    }
    printf("callbacks=%u IDR=0x%x IMR=0x%x PASS\n", count, written, mask);
    return 0;
}
