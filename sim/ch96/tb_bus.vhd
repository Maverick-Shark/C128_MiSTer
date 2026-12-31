library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_bus is end;
architecture test of tb_bus is
    signal clk, we, expanded, cpu_owner, dma, c64 : std_logic := '0';
    signal reset, io_game, game : std_logic := '1';
    signal addr, translated : unsigned(15 downto 0) := (others => '0');
    signal di : unsigned(7 downto 0) := (others => '0');
    signal bank, vic_bank, rom : unsigned(1 downto 0);
    signal system_addr : unsigned(17 downto 0);
    signal cpu_data : unsigned(7 downto 0);
    signal rom_h, vic_cs, system_we : std_logic;
begin
    mmu: entity work.mmu8722 port map(
        sys256k=>expanded, cpumode=>'1', clk=>clk, reset=>reset,
        enable=>'1', cs_io=>'1', cs_lr=>'0', we=>we, addr=>addr, di=>di,
        tAddr=>translated, cpuBank=>bank, vicBank=>vic_bank, romBank=>rom);

    decoder: entity work.fpga64_buslogic port map(
        clk=>clk, reset=>reset, pure64=>'0', cpslk_mode=>'0', cpuHasBus=>cpu_owner,
        aec=>'1', dma_active=>dma, z80io=>'0', z80m1=>'0', ramData=>x"9A",
        ramDataFloat=>'0', bankSwitch=>"000", z80_n=>'1', c128_n=>c64,
        mmu_rombank=>rom, mmu_iosel=>'0', tAddr=>translated, cpuBank=>bank,
        vicBank=>vic_bank, cpslk_sense=>'1', io_game=>io_game, io_exrom=>'1',
        game=>game, exrom=>'1', io_rom=>'0', io_ext=>'0', io_data=>x"00",
        cpuWe=>we, cpuAddr=>addr, cpuData=>di, vicAddr=>x"2ABC",
        vicAddrFrom=>(others=>'0'), vicAddrTo=>(others=>'0'), vicFetchMix=>'0',
        vicData=>x"67", sidData=>x"00", mmuData=>x"00", vdcData=>x"00",
        colorData=>x"0", cia1Data=>x"00", cia2Data=>x"00", lastVicData=>x"00",
        systemAddr=>system_addr, systemWe=>system_we, dataToCpu=>cpu_data,
        cs_vic=>vic_cs, cs_romH=>rom_h);

    process
        procedure tick is
        begin
            wait for 1 ns; clk <= '1'; wait for 1 ns; clk <= '0';
        end;
        procedure write_reg(n, value : natural) is
        begin
            addr <= to_unsigned(16#D500#+n,16); di <= to_unsigned(value,8);
            we <= '1'; tick; we <= '0';
        end;
        procedure check_page(a, expected, b : natural) is
        begin
            addr <= to_unsigned(a,16); wait for 1 ns;
            assert translated=expected and bank=b
                report "MMU mismatch at " & to_hstring(addr) severity failure;
        end;
    begin
        tick; reset <= '0';
        write_reg(0,16#FF#); -- bank 3, RAM throughout
        check_page(16#8034#,16#8034#,1);
        expanded <= '1';
        check_page(16#8034#,16#8034#,3);
        write_reg(8,3); write_reg(7,16#80#);
        check_page(16#0034#,16#8034#,3);
        check_page(16#8034#,16#0034#,3);
        write_reg(10,3); write_reg(9,16#D5#);
        check_page(16#D534#,16#0134#,3);
        write_reg(0,16#FE#); -- I/O must defeat reverse translation
        check_page(16#D534#,16#D534#,3);
        write_reg(0,16#F2#); -- ROM must also defeat reverse translation
        check_page(16#8034#,16#8034#,3);
        assert rom="00" severity failure;
        write_reg(6,16#8C#); -- VIC bank 2, common low and high 1 KiB
        check_page(16#03FF#,16#03FF#,0);
        check_page(16#0400#,16#0400#,3);
        check_page(16#FBFF#,16#FBFF#,3);
        check_page(16#FC00#,16#FC00#,0);

        -- In native DMA both phases use the VIC bank, but the VIC
        -- must still fetch its own address when the CPU loses the bus.
        dma <= '1'; cpu_owner <= '1'; addr <= x"4123"; we <= '1'; wait for 1 ns;
        assert system_addr=("10" & x"4123") and system_we='1' severity failure;
        cpu_owner <= '0'; wait for 1 ns;
        assert system_addr=("10" & x"2ABC") and system_we='0' severity failure;

        -- The forced ROMH override must not enable Ultimax I/O.
        we <= '0'; dma <= '0'; c64 <= '1'; cpu_owner <= '1'; game <= '0';
        addr <= x"E000"; wait for 1 ns;
        assert rom_h='1' severity failure;
        addr <= x"D020"; wait for 1 ns;
        assert vic_cs='0' and cpu_data=x"9A" severity failure;
        io_game <= '0'; wait for 1 ns;
        assert vic_cs='1' and cpu_data=x"67" severity failure;
        report "PASS MMU banking, native VIC fetches during DMA and Ultimax I/O";
        wait;
    end process;
end architecture;
