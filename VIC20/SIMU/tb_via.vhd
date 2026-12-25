--------------------------------------------------------------------------------
-- Test bench : tb_via
--
-- Function:
--   Stand-alone test bench of the VIA_R6522 core (6522 VIA). It checks, one
--   by one, the behaviours of the 6522 data sheet that the VIC-20 KERNAL
--   and VIC-20 programs rely on.
--
--   Bus model: the VIA is driven like the 6502 of the project drives it.
--   CS, R/W, RS and the write data change just after a Phy2 rising edge;
--   the VIA takes a write on the next rising edge, and read data is
--   sampled on that edge (value just before the edge), as the CPU does.
--   Phy2 period = 1 us = one CPU cycle, so cycle counts are microseconds.
--
--   Each check prints "PASS" or "FAIL" with the read and expected values.
--   The bench never stops on a failure: the summary at the end gives the
--   number of failed checks. Test groups:
--     T01 reset values          T13 port A latch (ACR bit 0)
--     T02 DDR read-back         T14 port B latch (ACR bit 1)
--     T03 port outputs          T15 T1 free-run period
--     T04 port A read           T16 T1C-H write reloads T1
--     T05 port B read           T17 T1 counter / latch reads
--     T06 ORA without handshake T18 T1 one-shot
--     T07 ACR / PCR read-back   T19 Timer 2 (interval mode)
--     T08 IER set / clear       T20 shift register read-back
--     T09 CA1 flag, IRQ, IFR7   T21 CA2 / CB2 manual outputs
--     T10 CA1 positive edge     T22 CA2 / CB2 input flags
--     T11 CA1 flag clear rules  T23 T1 period with the VIC-20 latch $4289
--     T12 CB1 flag              T24 CA2 / CB2 handshake and pulse outputs
--                               T25 T2 pulse counting on PB6
--                               T26 T1 output on PB7
--                               T27 shift register, 8 modes
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.define.all;

entity tb_via is
end tb_via;

architecture sim of tb_via is

  constant T_CYC : time := 1 us;

  signal Phy2    : std_logic := '0';
  signal Rst_n   : std_logic := '0';
  signal CS1     : std_logic := '0';
  signal CS2_n   : std_logic := '1';
  signal Rw_n    : std_logic := '1';
  signal RS      : std_logic_vector(3 downto 0) := x"0";
  signal Qin     : std_logic_vector(7 downto 0) := x"00";
  signal CA1     : std_logic := '1';
  signal CB1     : std_logic := '1';
  signal CA2_In  : std_logic := '1';
  signal CB2_In  : std_logic := '1';
  signal PA_In   : std_logic_vector(7 downto 0) := x"FF";
  signal PB_In   : std_logic_vector(7 downto 0) := x"FF";
  signal IRQ_n   : std_logic;
  signal CA2_OE  : std_logic;
  signal CB2_OE  : std_logic;
  signal CA2_Out : std_logic;
  signal CB2_Out : std_logic;
  signal CB1_OE  : std_logic;
  signal CB1_Out : std_logic;
  signal PA_Out  : std_logic_vector(7 downto 0);
  signal PA_OE   : std_logic_vector(7 downto 0);
  signal PB_Out  : std_logic_vector(7 downto 0);
  signal PB_OE   : std_logic_vector(7 downto 0);
  signal QOut    : std_logic_vector(7 downto 0);

  signal Cycle   : natural := 0;      -- number of Phy2 rising edges so far
  signal Done    : boolean := false;

begin

  UUT : entity work.VIA_R6522
    port map ( Phy2    => Phy2,
               rst_n   => Rst_n,
               cs1     => CS1,
               cs2_n   => CS2_n,
               Rw_n    => Rw_n,
               CA1     => CA1,
               CB1     => CB1,
               CA2_In  => CA2_In,
               CB2_In  => CB2_In,
               RS      => RS,
               Qin     => Qin,
               PA_In   => PA_In,
               PB_In   => PB_In,
               IRQ_n   => IRQ_n,
               CA2_OE  => CA2_OE,
               CB2_OE  => CB2_OE,
               CA2_Out => CA2_Out,
               CB2_Out => CB2_Out,
               CB1_OE  => CB1_OE,
               CB1_Out => CB1_Out,
               PA_Out  => PA_Out,
               PA_OE   => PA_OE,
               PB_Out  => PB_Out,
               PB_OE   => PB_OE,
               QOut    => QOut
             );

  -- Phy2: 1 MHz, one rising edge per CPU cycle
  process
  begin
    while not Done loop
      Phy2 <= '0';
      wait for T_CYC / 2;
      Phy2 <= '1';
      wait for T_CYC / 2;
    end loop;
    wait;
  end process;

  -- Cycle counter: read just after an edge, it gives the index of that edge
  process(Phy2)
  begin
    if rising_edge(Phy2) then
      Cycle <= Cycle + 1;
    end if;
  end process;

  ------------------------------------------------------------------------------
  -- Stimulus and checks
  ------------------------------------------------------------------------------
  process
    variable nerr    : natural := 0;
    variable nchk    : natural := 0;
    variable wr_edge : natural := 0;   -- edge that took the last write
    variable v       : std_logic_vector(7 downto 0);
    variable found   : boolean;
    variable t0, t1  : natural;
    variable ok      : boolean;
    variable cb2_s   : std_logic_vector(0 to 511);  -- CB2_Out, one sample per cycle
    variable irq_s   : std_logic_vector(0 to 511);  -- IRQ_n, one sample per cycle
    variable cb1_s   : std_logic_vector(0 to 511);  -- CB1_Out, one sample per cycle
    variable off, t  : integer;
    variable bits    : std_logic_vector(7 downto 0);
    variable clk_old : std_logic;                   -- previous CB1_Out level
    variable n       : natural;                     -- CB1 falling edges seen
    constant bits_of_b3 : std_logic_vector(7 downto 0) := x"B3";  -- SR test bytes
    constant bits_of_4c : std_logic_vector(7 downto 0) := x"4C";

    -- Wait for n Phy2 cycles with the VIA not selected
    procedure idle(n : natural) is
    begin
      for i in 1 to n loop
        wait until rising_edge(Phy2);
      end loop;
    end procedure;

    -- CPU write cycle: register r <= d
    procedure wr(r : natural; d : std_logic_vector(7 downto 0)) is
    begin
      CS1 <= '1'; CS2_n <= '0'; Rw_n <= '0';
      RS  <= std_logic_vector(to_unsigned(r, 4));
      Qin <= d;
      wait until rising_edge(Phy2);
      wr_edge := Cycle;
      CS1 <= '0'; CS2_n <= '1'; Rw_n <= '1';
    end procedure;

    -- CPU read cycle: d <= register r (value just before the edge)
    procedure rd(r : natural; d : out std_logic_vector(7 downto 0)) is
    begin
      CS1 <= '1'; CS2_n <= '0'; Rw_n <= '1';
      RS  <= std_logic_vector(to_unsigned(r, 4));
      wait until rising_edge(Phy2);
      d := QOut;
      CS1 <= '0'; CS2_n <= '1';
    end procedure;

    procedure pass_fail(name : string; good : boolean; detail : string) is
    begin
      nchk := nchk + 1;
      if good then
        report "PASS  " & name & "  (" & detail & ")";
      else
        nerr := nerr + 1;
        report "FAIL  " & name & "  (" & detail & ")" severity error;
      end if;
    end procedure;

    -- Compare the bits of mask only
    procedure chk(name : string; got, exp : std_logic_vector(7 downto 0);
                  mask : std_logic_vector(7 downto 0) := x"FF") is
    begin
      pass_fail(name, (got and mask) = (exp and mask),
                "read $" & to_hstring(got) & ", expected $" & to_hstring(exp) &
                ", mask $" & to_hstring(mask));
    end procedure;

    -- Read register r and check it
    procedure rd_chk(name : string; r : natural; exp : std_logic_vector(7 downto 0);
                     mask : std_logic_vector(7 downto 0) := x"FF") is
      variable d : std_logic_vector(7 downto 0);
    begin
      rd(r, d);
      chk(name, d, exp, mask);
    end procedure;

    procedure chk_bit(name : string; got, exp : std_logic) is
    begin
      pass_fail(name, got = exp,
                "read " & std_logic'image(got) & ", expected " & std_logic'image(exp));
    end procedure;

    procedure chk_int(name : string; got, lo, hi : integer) is
    begin
      pass_fail(name, got >= lo and got <= hi,
                "measured " & integer'image(got) & ", expected " &
                integer'image(lo) & " to " & integer'image(hi));
    end procedure;

    -- Check CA2_Out (or another line given in got) a quarter cycle after
    -- the last Phy2 edge, i.e. in the middle of the low phase of Phy2
    procedure chk_ca2(name : string; exp : std_logic; got : std_logic := 'X') is
    begin
      wait for T_CYC / 4;
      if got = 'X' then
        chk_bit(name, CA2_Out, exp);
      else
        chk_bit(name, got, exp);
      end if;
    end procedure;

    -- Same for CB2_Out
    procedure chk_cb2(name : string; exp : std_logic; got : std_logic := 'X') is
    begin
      wait for T_CYC / 4;
      if got = 'X' then
        chk_bit(name, CB2_Out, exp);
      else
        chk_bit(name, got, exp);
      end if;
    end procedure;

    -- One negative pulse on PB6: 4 cycles low, then 4 cycles high
    procedure pb6_pulse is
    begin
      PB_In(6) <= '0';
      idle(4);
      PB_In(6) <= '1';
      idle(4);
    end procedure;

    -- Check PB_Out(7) a quarter cycle after the last Phy2 edge
    procedure chk_pb7(name : string; exp : std_logic) is
    begin
      wait for T_CYC / 4;
      chk_bit(name, PB_Out(7), exp);
    end procedure;

    -- Wait at most max Phy2 edges for PB_Out(7) = lvl (seen a quarter cycle
    -- after the edge); at = index of the edge that made the change
    procedure wait_pb7(lvl : std_logic; max : natural; f : out boolean; at : out natural) is
      variable c : natural;
    begin
      f  := false;
      at := 0;
      for i in 1 to max loop
        wait until rising_edge(Phy2);
        c := Cycle;                      -- same reading point as wr_edge
        wait for T_CYC / 4;
        if PB_Out(7) = lvl then
          f  := true;
          at := c;
          exit;
        end if;
      end loop;
    end procedure;

    -- Record CB2_Out, CB1_Out and IRQ_n during n cycles, a quarter cycle after each
    -- edge. Sample i is taken after edge (start + i + 1): i + 1 = number of
    -- cycles from the edge that took the last access.
    procedure rec(n : natural) is
    begin
      for i in 0 to n - 1 loop
        wait until rising_edge(Phy2);
        wait for T_CYC / 4;
        cb2_s(i) := CB2_Out;
        cb1_s(i) := CB1_Out;
        irq_s(i) := IRQ_n;
      end loop;
    end procedure;

    -- Look in the samples s(0 to n - 1) for nbits bits sent one every p
    -- samples, bit 7 of pat first (pat repeats every 8 bits). Each bit must
    -- be stable over the middle half of its time (the whole sample when
    -- p = 1). Returns the sample of the first bit, or -1 when no offset up to
    -- max_off fits.
    function find_bits(s : std_logic_vector; n : natural;
                       pat : std_logic_vector(7 downto 0);
                       nbits, p, max_off : natural) return integer is
      variable good : boolean;
      variable m    : natural;
    begin
      m := p / 4;
      for o in 0 to max_off loop
        exit when o + nbits * p > n;
        good := true;
        for k in 0 to nbits - 1 loop
          for j in o + k * p + m to o + (k + 1) * p - 1 - m loop
            if s(j) /= pat(7 - (k mod 8)) then
              good := false;
            end if;
          end loop;
        end loop;
        if good then
          return o;
        end if;
      end loop;
      return -1;
    end function;

    -- First sample at '0' in s(0 to n - 1), -1 if none
    function first_low(s : std_logic_vector; n : natural) return integer is
    begin
      for i in 0 to n - 1 loop
        if s(i) = '0' then
          return i;
        end if;
      end loop;
      return -1;
    end function;

    -- True when s(a to n - 1) never changes
    function stable(s : std_logic_vector; a, n : natural) return boolean is
    begin
      for i in a to n - 1 loop
        if s(i) /= s(a) then
          return false;
        end if;
      end loop;
      return true;
    end function;

    -- Check CB2_OE a quarter cycle after the last Phy2 edge (read after the
    -- wait, so that a register written on that edge is seen)
    procedure chk_cb2oe(name : string; exp : std_logic) is
    begin
      wait for T_CYC / 4;
      chk_bit(name, CB2_OE, exp);
    end procedure;

    -- Same for CB1_OE
    procedure chk_cb1oe(name : string; exp : std_logic) is
    begin
      wait for T_CYC / 4;
      chk_bit(name, CB1_OE, exp);
    end procedure;

    -- Number of rising edges (0 -> 1) in s(0 to n - 1)
    function n_rise(s : std_logic_vector; n : natural) return natural is
      variable c : natural := 0;
    begin
      for i in 1 to n - 1 loop
        if s(i - 1) = '0' and s(i) = '1' then
          c := c + 1;
        end if;
      end loop;
      return c;
    end function;

    -- True when s changes at least twice and every complete level (between
    -- two changes) lasts h samples
    function levels_ok(s : std_logic_vector; n, h : natural) return boolean is
      variable last : integer := -1;    -- sample of the last change
      variable nb   : natural := 0;     -- complete levels seen
    begin
      for i in 1 to n - 1 loop
        if s(i) /= s(i - 1) then
          if last >= 0 then
            if i - last /= h then
              return false;
            end if;
            nb := nb + 1;
          end if;
          last := i;
        end if;
      end loop;
      return nb > 0;
    end function;

    -- CB2 (c2) just before each of the first 8 CB1 (c1) rising edges, where
    -- the receiving device takes the bits; first bit in bit 7
    function bits_at_rise(c1, c2 : std_logic_vector; n : natural) return std_logic_vector is
      variable b : std_logic_vector(7 downto 0) := (others => 'U');
      variable k : integer := 7;
    begin
      for i in 1 to n - 1 loop
        if c1(i - 1) = '0' and c1(i) = '1' and k >= 0 then
          b(k) := c2(i - 1);
          k    := k - 1;
        end if;
      end loop;
      return b;
    end function;

    -- External SR clock, shift in: CB2_In <= b, then one CB1 pulse
    -- (6 cycles low, 6 cycles high); the VIA takes the bit on the rising edge
    procedure cb1_in_bit(b : std_logic) is
    begin
      CB2_In <= b;
      CB1    <= '0';
      idle(6);
      CB1    <= '1';
      idle(6);
    end procedure;

    -- Same, but CB2_In holds b only from 2 cycles before the CB1 rising edge
    -- to 1 cycle after it, and the opposite value the rest of the time. The
    -- edge is seen 2 cycles late (synchroniser), so the core must take CB2
    -- with the same delay as CB1: the pin itself already shows not b.
    procedure cb1_in_bit_short(b : std_logic) is
    begin
      CB2_In <= not b;
      CB1    <= '0';
      idle(4);
      CB2_In <= b;
      idle(2);
      CB1    <= '1';
      idle(1);
      CB2_In <= not b;
      idle(5);
    end procedure;

    -- External SR clock, shift out: one CB1 pulse; b = CB2_Out just before
    -- the rising edge, where the receiving device takes the bit
    procedure cb1_out_bit(b : out std_logic) is
    begin
      CB1 <= '0';
      idle(6);
      wait for T_CYC / 4;
      b   := CB2_Out;
      CB1 <= '1';
      idle(6);
    end procedure;

    -- Wait at most max cycles for IRQ_n = '0', as seen by the CPU on an edge
    procedure wait_irq(max : natural; f : out boolean; at : out natural) is
    begin
      f  := false;
      at := 0;
      for i in 1 to max loop
        wait until rising_edge(Phy2);
        if IRQ_n = '0' then
          f  := true;
          at := Cycle;
          exit;
        end if;
      end loop;
    end procedure;

    -- Read IFR until bit b is set (at most max cycles)
    procedure wait_flag(b : natural; max : natural; f : out boolean) is
      variable d : std_logic_vector(7 downto 0);
    begin
      f := false;
      for i in 1 to max loop
        rd(13, d);
        if d(b) = '1' then
          f := true;
          exit;
        end if;
      end loop;
    end procedure;

    -- Measure n T1 periods with IRQ enabled; each IRQ is acknowledged by a
    -- T1C-L read, as the VIC-20 KERNAL does (BIT $9124)
    procedure t1_periods(name : string; n : natural; period : natural) is
      variable f     : boolean;
      variable ta, tb : natural;
      variable d     : std_logic_vector(7 downto 0);
    begin
      wait_irq(period + 10, f, ta);
      pass_fail(name & ": first IRQ", f, "IRQ_n low within " & integer'image(period + 10) & " cycles");
      if not f then
        return;
      end if;
      for i in 1 to n loop
        rd(4, d);                                    -- acknowledge
        wait_irq(period + 10, f, tb);
        if f then
          chk_int(name & ": period " & integer'image(i), tb - ta, period, period);
          ta := tb;
        else
          pass_fail(name & ": period " & integer'image(i), false, "no IRQ");
          return;
        end if;
      end loop;
      rd(4, d);
    end procedure;

  begin
    report "==== tb_via: start ====";

    ----------------------------------------------------------------------------
    -- T01 reset values
    ----------------------------------------------------------------------------
    Rst_n <= '0';
    idle(5);
    Rst_n <= '1';
    idle(2);
    rd_chk("T01 DDRB after reset", 2, x"00");
    rd_chk("T01 DDRA after reset", 3, x"00");
    rd_chk("T01 ACR after reset", 11, x"00");
    rd_chk("T01 PCR after reset", 12, x"00");
    rd_chk("T01 IER after reset (bit 7 reads 1)", 14, x"80");
    rd_chk("T01 IFR after reset", 13, x"00");
    chk_bit("T01 IRQ_n after reset", IRQ_n, '1');
    idle(100);
    rd_chk("T01 IFR 100 cycles after reset (T1 one-shot not armed)", 13, x"00");

    ----------------------------------------------------------------------------
    -- T02 DDR read-back
    ----------------------------------------------------------------------------
    wr(3, x"0F");
    rd_chk("T02 DDRA read-back", 3, x"0F");
    wr(2, x"F0");
    rd_chk("T02 DDRB read-back", 2, x"F0");

    ----------------------------------------------------------------------------
    -- T03 port outputs: OE = DDR, output value = OR on the output bits
    ----------------------------------------------------------------------------
    wr(1, x"A5");
    wr(0, x"3C");
    idle(1);
    chk("T03 PA_OE = DDRA", PA_OE, x"0F");
    chk("T03 PA_Out = ORA on output bits", PA_Out, x"05", x"0F");
    chk("T03 PB_OE = DDRB", PB_OE, x"F0");
    chk("T03 PB_Out = ORB on output bits", PB_Out, x"30", x"F0");

    ----------------------------------------------------------------------------
    -- T04 port A read: always the pin levels, even for output bits
    ----------------------------------------------------------------------------
    wr(3, x"FF");
    wr(1, x"00");
    PA_In <= x"5A";
    idle(3);
    rd_chk("T04 IRA ($1) = PA pins, DDRA=$FF ORA=$00", 1, x"5A");

    ----------------------------------------------------------------------------
    -- T05 port B read: ORB on output bits, pins on input bits
    ----------------------------------------------------------------------------
    wr(2, x"0F");
    wr(0, x"05");
    PB_In <= x"A3";
    idle(3);
    rd_chk("T05 IRB ($0), DDRB=$0F ORB=$05 pins=$A3", 0, x"A5");

    ----------------------------------------------------------------------------
    -- T06 ORA without handshake ($F)
    ----------------------------------------------------------------------------
    wr(15, x"66");
    idle(1);
    chk("T06 write $F updates ORA (PA_Out)", PA_Out, x"66");
    PA_In <= x"C3";
    idle(3);
    rd_chk("T06 read $F = PA pins", 15, x"C3");

    ----------------------------------------------------------------------------
    -- T07 ACR / PCR read-back
    ----------------------------------------------------------------------------
    wr(11, x"5A");
    rd_chk("T07 ACR read-back", 11, x"5A");
    wr(11, x"00");
    wr(12, x"A5");
    rd_chk("T07 PCR read-back", 12, x"A5");
    wr(12, x"00");

    ----------------------------------------------------------------------------
    -- T08 IER: bit 7 = 1 sets the bits at 1, bit 7 = 0 clears them
    ----------------------------------------------------------------------------
    wr(14, x"7F");
    rd_chk("T08 IER after $7F (clear all)", 14, x"80");
    wr(14, x"C0");
    rd_chk("T08 IER after $C0 (set T1)", 14, x"C0");
    wr(14, x"82");
    rd_chk("T08 IER after $82 (set CA1, T1 kept)", 14, x"C2");
    wr(14, x"02");
    rd_chk("T08 IER after $02 (clear CA1, T1 kept)", 14, x"C0");
    wr(14, x"40");
    rd_chk("T08 IER after $40 (clear T1)", 14, x"80");

    ----------------------------------------------------------------------------
    -- T09 CA1 flag (falling edge), IRQ output and IFR bit 7
    ----------------------------------------------------------------------------
    wr(12, x"00");                       -- CA1 active on falling edge
    wr(13, x"7F");                       -- clear all flags
    CA1 <= '0';
    idle(4);
    rd_chk("T09 IFR1 set by CA1 falling edge, IFR7=0 (not enabled)", 13, x"02", x"82");
    chk_bit("T09 IRQ_n stays high when CA1 not enabled", IRQ_n, '1');
    wr(14, x"82");
    idle(1);
    rd_chk("T09 IFR7=1 once CA1 is enabled", 13, x"82", x"82");
    chk_bit("T09 IRQ_n low when CA1 enabled", IRQ_n, '0');
    wr(13, x"02");
    idle(1);
    rd_chk("T09 IFR1 cleared by writing 1 into IFR", 13, x"00", x"82");
    chk_bit("T09 IRQ_n high again", IRQ_n, '1');
    wr(14, x"7F");
    CA1 <= '1';
    idle(4);
    rd_chk("T09 CA1 rising edge ignored when PCR bit 0 = 0", 13, x"00", x"02");

    ----------------------------------------------------------------------------
    -- T10 CA1 positive edge (PCR bit 0 = 1)
    ----------------------------------------------------------------------------
    wr(12, x"01");
    CA1 <= '0';
    idle(4);
    rd_chk("T10 CA1 falling edge ignored when PCR bit 0 = 1", 13, x"00", x"02");
    CA1 <= '1';
    idle(4);
    rd_chk("T10 CA1 rising edge sets IFR1 when PCR bit 0 = 1", 13, x"02", x"02");
    wr(13, x"7F");

    ----------------------------------------------------------------------------
    -- T11 CA1 flag: cleared by ORA access at $1, kept by ORA access at $F
    ----------------------------------------------------------------------------
    CA1 <= '0'; idle(4); CA1 <= '1'; idle(4);           -- set IFR1
    rd(15, v);
    rd_chk("T11 IFR1 kept after reading $F", 13, x"02", x"02");
    rd(1, v);
    rd_chk("T11 IFR1 cleared by reading $1", 13, x"00", x"02");
    CA1 <= '0'; idle(4); CA1 <= '1'; idle(4);
    wr(15, x"00");
    rd_chk("T11 IFR1 kept after writing $F", 13, x"02", x"02");
    wr(1, x"00");
    rd_chk("T11 IFR1 cleared by writing $1", 13, x"00", x"02");
    wr(13, x"7F");

    ----------------------------------------------------------------------------
    -- T12 CB1 flag (IFR4), cleared by ORB access
    ----------------------------------------------------------------------------
    wr(12, x"00");                       -- CB1 active on falling edge
    CB1 <= '0';
    idle(4);
    rd_chk("T12 IFR4 set by CB1 falling edge", 13, x"10", x"10");
    rd(0, v);
    rd_chk("T12 IFR4 cleared by reading ORB", 13, x"00", x"10");
    CB1 <= '1'; idle(4);
    rd_chk("T12 CB1 rising edge ignored when PCR bit 4 = 0", 13, x"00", x"10");
    CB1 <= '0'; idle(4);
    wr(0, x"00");
    rd_chk("T12 IFR4 cleared by writing ORB", 13, x"00", x"10");
    wr(12, x"10");                       -- CB1 active on rising edge
    CB1 <= '1'; idle(4);
    rd_chk("T12 CB1 rising edge sets IFR4 when PCR bit 4 = 1", 13, x"10", x"10");
    wr(13, x"7F");
    wr(12, x"00");

    ----------------------------------------------------------------------------
    -- T13 port A latch: IRA frozen at the active CA1 edge
    ----------------------------------------------------------------------------
    wr(11, x"01");
    PA_In <= x"11";
    idle(3);
    CA1 <= '0';                          -- active edge (PCR bit 0 = 0)
    idle(4);
    PA_In <= x"22";
    idle(3);
    rd_chk("T13 IRA latched at the CA1 edge", 1, x"11");
    wr(11, x"00");
    rd_chk("T13 IRA follows the pins once the latch is off", 1, x"22");
    CA1 <= '1';
    idle(4);
    wr(13, x"7F");

    ----------------------------------------------------------------------------
    -- T14 port B latch: input bits frozen at the active CB1 edge
    ----------------------------------------------------------------------------
    wr(11, x"02");
    wr(2, x"0F");
    wr(0, x"05");
    PB_In <= x"30";
    idle(3);
    CB1 <= '1'; idle(4);
    CB1 <= '0';                          -- active edge (PCR bit 4 = 0)
    idle(4);
    PB_In <= x"C0";
    idle(3);
    rd_chk("T14 IRB: latched input bits + ORB output bits", 0, x"35");
    wr(11, x"00");
    rd_chk("T14 IRB follows the pins once the latch is off", 0, x"C5");
    CB1 <= '1';
    idle(4);
    wr(13, x"7F");

    ----------------------------------------------------------------------------
    -- T15 T1 free-run: period N + 2 cycles (N = 10)
    ----------------------------------------------------------------------------
    wr(11, x"40");
    wr(14, x"7F");
    wr(14, x"C0");
    wr(4, x"0A");
    wr(5, x"00");
    t1_periods("T15 T1 free-run N=10", 3, 12);
    wr(14, x"7F");

    ----------------------------------------------------------------------------
    -- T16 writing T1C-H loads the counter at once
    ----------------------------------------------------------------------------
    wr(4, x"FF");
    wr(5, x"F0");                        -- long period: $F0FF
    idle(40);
    wr(13, x"7F");
    wr(14, x"C0");
    wr(4, x"10");
    wr(5, x"00");                        -- N = $0010, must restart now
    t0 := wr_edge;
    wait_irq(200, found, t1);
    pass_fail("T16 IRQ after T1C-H write with N=$0010", found, "within 200 cycles");
    if found then
      chk_int("T16 delay from T1C-H write to IRQ", t1 - t0, 17, 19);
    end if;
    wr(14, x"7F");
    wait_flag(6, 40, found);
    pass_fail("T16 IFR6 set again (free-run)", found, "within 40 cycles");
    wr(5, x"00");
    rd_chk("T16 IFR6 cleared by writing T1C-H", 13, x"00", x"40");

    ----------------------------------------------------------------------------
    -- T17 T1 reads: $4/$5 = counter, $6/$7 = latch; T1C-L read clears IFR6
    ----------------------------------------------------------------------------
    wr(4, x"00");
    wr(5, x"30");                        -- counter = $3000
    wr(7, x"55");                        -- latch high only
    rd(5, v);
    pass_fail("T17 T1C-H ($5) reads the counter high byte",
              v = x"2F" or v = x"30", "read $" & to_hstring(v) & ", expected $2F or $30");
    rd_chk("T17 T1L-H ($7) reads the latch high byte", 7, x"55");
    rd_chk("T17 T1L-L ($6) reads the latch low byte", 6, x"00");
    rd(4, v);
    pass_fail("T17 T1C-L ($4) reads the counter low byte",
              v = x"FB" or v = x"FA" or v = x"F9" or v = x"FC",
              "read $" & to_hstring(v) & ", expected about $FB (4 cycles after the load)");
    wr(4, x"10");
    wr(5, x"00");
    wait_flag(6, 40, found);
    pass_fail("T17 IFR6 set", found, "within 40 cycles");
    rd(4, v);
    rd_chk("T17 IFR6 cleared by reading T1C-L", 13, x"00", x"40");

    ----------------------------------------------------------------------------
    -- T18 T1 one-shot: a single interrupt after the T1C-H write
    ----------------------------------------------------------------------------
    wr(11, x"00");
    wr(13, x"7F");
    wr(14, x"C0");
    wr(4, x"20");
    wr(5, x"00");
    wait_irq(100, found, t1);
    pass_fail("T18 one-shot: first IRQ", found, "within 100 cycles");
    rd(4, v);                            -- acknowledge
    wait_irq(70000, found, t1);
    pass_fail("T18 one-shot: no second IRQ in 70000 cycles", not found,
              "a counter wrap takes 65536 cycles");
    wr(14, x"7F");

    ----------------------------------------------------------------------------
    -- T19 Timer 2, interval mode (ACR bit 5 = 0)
    ----------------------------------------------------------------------------
    wr(11, x"00");
    wr(13, x"7F");
    wr(14, x"A0");                       -- enable T2
    wr(8, x"10");
    wr(9, x"00");                        -- N = $0010
    t0 := wr_edge;
    wait_irq(100, found, t1);
    pass_fail("T19 T2 IRQ", found, "within 100 cycles");
    if found then
      chk_int("T19 delay from T2C-H write to IRQ", t1 - t0, 17, 19);
      rd(8, v);
      idle(1);
      chk_bit("T19 IRQ_n high after reading T2C-L", IRQ_n, '1');
      wait_irq(70000, found, t1);
      pass_fail("T19 T2 one-shot: no second IRQ in 70000 cycles", not found, "T2 never reloads");
    end if;
    wr(14, x"7F");
    wr(8, x"00");
    wr(9, x"40");
    rd(9, v);
    pass_fail("T19 T2C-H ($9) reads the counter high byte",
              v = x"3F" or v = x"40", "read $" & to_hstring(v) & ", expected $3F or $40");
    -- Counter reads that a latch read cannot fake: the low byte has moved
    -- away from the written value, the high byte has borrowed ($01 -> $00)
    wr(8, x"05");
    wr(9, x"01");                        -- counter = $0105
    idle(10);
    rd(8, v);
    pass_fail("T19 T2C-L ($8) reads the counter low byte",
              v = x"F9" or v = x"FA" or v = x"FB" or v = x"FC",
              "read $" & to_hstring(v) & ", expected about $FB (11 cycles after the load of $0105)");
    rd(9, v);
    pass_fail("T19 T2C-H ($9) reads the counter high byte after a borrow",
              v = x"00", "read $" & to_hstring(v) & ", expected $00 (counter $00Fx)");

    ----------------------------------------------------------------------------
    -- T20 shift register read-back (SR disabled, ACR bits 4-2 = 000)
    ----------------------------------------------------------------------------
    wr(10, x"A5");
    rd_chk("T20 SR read-back", 10, x"A5");

    ----------------------------------------------------------------------------
    -- T21 CA2 / CB2 manual outputs (PCR 110 = low, 111 = high)
    ----------------------------------------------------------------------------
    wr(12, x"0E");
    idle(1);
    chk_bit("T21 CA2_OE with PCR=$0E", CA2_OE, '1');
    chk_bit("T21 CA2_Out high with PCR=$0E", CA2_Out, '1');
    wr(12, x"0C");
    idle(1);
    chk_bit("T21 CA2_Out low with PCR=$0C", CA2_Out, '0');
    wr(12, x"E0");
    idle(1);
    chk_bit("T21 CB2_OE with PCR=$E0", CB2_OE, '1');
    chk_bit("T21 CB2_Out high with PCR=$E0", CB2_Out, '1');
    wr(12, x"C0");
    idle(1);
    chk_bit("T21 CB2_Out low with PCR=$C0", CB2_Out, '0');
    wr(12, x"00");
    idle(1);
    chk_bit("T21 CA2_OE low with PCR=$00 (input)", CA2_OE, '0');

    ----------------------------------------------------------------------------
    -- T22 CA2 input flag (IFR0)
    ----------------------------------------------------------------------------
    wr(13, x"7F");
    CA2_In <= '0';                       -- falling edge, PCR CA2 = 000
    idle(4);
    rd_chk("T22 IFR0 set by CA2 falling edge", 13, x"01", x"01");
    rd(1, v);
    rd_chk("T22 IFR0 cleared by reading ORA ($1)", 13, x"00", x"01");
    CA2_In <= '1';
    idle(4);
    wr(12, x"02");                       -- CA2 independent, falling edge
    CA2_In <= '0';
    idle(4);
    rd(1, v);
    rd_chk("T22 independent mode: IFR0 kept after reading ORA", 13, x"01", x"01");
    wr(13, x"01");
    rd_chk("T22 independent mode: IFR0 cleared by writing IFR", 13, x"00", x"01");
    CA2_In <= '1';
    wr(12, x"00");
    idle(4);
    wr(13, x"7F");
    -- Rising edge selected by PCR bit 2
    wr(12, x"04");                       -- CA2 input, rising edge
    CA2_In <= '0';
    idle(4);
    rd_chk("T22 CA2 falling edge ignored when PCR bit 2 = 1", 13, x"00", x"01");
    CA2_In <= '1';
    idle(4);
    rd_chk("T22 CA2 rising edge sets IFR0 when PCR bit 2 = 1", 13, x"01", x"01");
    wr(13, x"7F");
    -- Output modes: the CA2 pin does not set IFR0
    wr(12, x"0C");                       -- CA2 manual output low
    CA2_In <= '0';
    idle(4);
    CA2_In <= '1';
    idle(4);
    rd_chk("T22 CA2 output mode: pin edges do not set IFR0", 13, x"00", x"01");
    wr(12, x"00");
    idle(4);
    wr(13, x"7F");
    -- CB2 input: same rules, IFR3, cleared by ORB ($0)
    CB2_In <= '0';                       -- falling edge, PCR CB2 = 000
    idle(4);
    rd_chk("T22 IFR3 set by CB2 falling edge", 13, x"08", x"08");
    rd(0, v);
    rd_chk("T22 IFR3 cleared by reading ORB ($0)", 13, x"00", x"08");
    CB2_In <= '1';
    idle(4);
    wr(12, x"20");                       -- CB2 independent, falling edge
    CB2_In <= '0';
    idle(4);
    rd(0, v);
    rd_chk("T22 CB2 independent mode: IFR3 kept after reading ORB", 13, x"08", x"08");
    wr(13, x"08");
    CB2_In <= '1';
    wr(12, x"C0");                       -- CB2 manual output low
    idle(4);
    CB2_In <= '0';
    idle(4);
    CB2_In <= '1';
    idle(4);
    rd_chk("T22 CB2 output mode: pin edges do not set IFR3", 13, x"00", x"08");
    wr(12, x"00");
    wr(13, x"7F");

    ----------------------------------------------------------------------------
    -- T23 VIC-20 jiffy IRQ: latch $4289 -> 17035 cycles
    ----------------------------------------------------------------------------
    wr(11, x"40");
    wr(13, x"7F");
    wr(14, x"C0");
    wr(4, x"89");
    wr(5, x"42");
    t1_periods("T23 T1 latch $4289", 2, 17035);
    wr(14, x"7F");

    ----------------------------------------------------------------------------
    -- T24 CA2 / CB2 handshake (PCR 100) and pulse (PCR 101) output modes
    --   CA2: triggered by a read or write of ORA at $1 (never $F)
    --   CB2: triggered by a write of ORB at $0 only
    --   pulse     : low during the cycle after the access, high one cycle later
    --   handshake : low after the access, high again on the active CA1 / CB1
    --               edge (PCR bit 0 / bit 4: 0 = falling, 1 = rising)
    -- The lines are sampled a quarter cycle after a Phy2 edge.
    ----------------------------------------------------------------------------
    wr(13, x"7F");
    CA1 <= '1';
    CB1 <= '1';
    idle(4);

    -- CA2 pulse mode, PCR = $0A
    wr(12, x"0A");
    idle(1);
    chk_ca2("T24 CA2 pulse mode: CA2_OE", '1', CA2_OE);
    chk_ca2("T24 CA2 pulse mode: high at rest", '1');
    rd(1, v);
    chk_ca2("T24 CA2 pulse: low in the cycle after a read of $1", '0');
    wait until rising_edge(Phy2);
    chk_ca2("T24 CA2 pulse: high again one cycle later", '1');
    wr(1, x"00");
    chk_ca2("T24 CA2 pulse: low in the cycle after a write of $1", '0');
    wait until rising_edge(Phy2);
    chk_ca2("T24 CA2 pulse: high again one cycle later (write)", '1');
    -- Two accesses in a row (6502 read-modify-write such as INC $9111):
    -- the second access starts a new pulse, the line stays low
    wr(1, x"00");
    wr(1, x"00");
    chk_ca2("T24 CA2 pulse: low after the second of two accesses in a row", '0');
    wait until rising_edge(Phy2);
    chk_ca2("T24 CA2 pulse: high one cycle after the second access", '1');
    rd(15, v);
    chk_ca2("T24 CA2 pulse: no pulse after a read of $F", '1');
    wr(15, x"00");
    chk_ca2("T24 CA2 pulse: no pulse after a write of $F", '1');

    -- CA2 handshake, active CA1 edge falling, PCR = $08
    wr(12, x"08");
    idle(1);
    chk_ca2("T24 CA2 handshake: high at rest", '1');
    rd(1, v);
    idle(5);
    chk_ca2("T24 CA2 handshake: low after a read of $1, until CA1", '0');
    CA1 <= '0';                          -- active edge
    idle(5);
    chk_ca2("T24 CA2 handshake: high again on CA1 falling edge", '1');
    wr(1, x"00");
    idle(2);
    chk_ca2("T24 CA2 handshake: low after a write of $1", '0');
    CA1 <= '1';                          -- inactive edge
    idle(5);
    chk_ca2("T24 CA2 handshake: CA1 rising edge ignored (PCR bit 0 = 0)", '0');
    CA1 <= '0';                          -- active edge
    idle(5);
    chk_ca2("T24 CA2 handshake: high again on the next falling edge", '1');
    rd(15, v);
    idle(2);
    chk_ca2("T24 CA2 handshake: not triggered by a read of $F", '1');
    wr(15, x"00");
    idle(2);
    chk_ca2("T24 CA2 handshake: not triggered by a write of $F", '1');

    -- CA2 handshake, active CA1 edge rising, PCR = $09 (CA1 is low here)
    wr(12, x"09");
    rd(1, v);
    idle(2);
    chk_ca2("T24 CA2 handshake ($09): low after a read of $1", '0');
    CA1 <= '1';                          -- active edge
    idle(5);
    chk_ca2("T24 CA2 handshake ($09): high again on CA1 rising edge", '1');

    -- CB2 handshake, active CB1 edge falling, PCR = $80
    wr(12, x"80");
    idle(1);
    chk_cb2("T24 CB2 handshake: CB2_OE", '1', CB2_OE);
    chk_cb2("T24 CB2 handshake: high at rest", '1');
    rd(0, v);
    idle(2);
    chk_cb2("T24 CB2 handshake: not triggered by a read of $0", '1');
    wr(0, x"00");
    idle(5);
    chk_cb2("T24 CB2 handshake: low after a write of $0, until CB1", '0');
    CB1 <= '0';                          -- active edge
    idle(5);
    chk_cb2("T24 CB2 handshake: high again on CB1 falling edge", '1');

    -- CB2 handshake, active CB1 edge rising, PCR = $90 (CB1 is low here)
    wr(12, x"90");
    wr(0, x"00");
    idle(2);
    chk_cb2("T24 CB2 handshake ($90): low after a write of $0", '0');
    CB1 <= '1';                          -- active edge
    idle(5);
    chk_cb2("T24 CB2 handshake ($90): high again on CB1 rising edge", '1');

    -- CB2 pulse mode, PCR = $A0
    wr(12, x"A0");
    idle(1);
    chk_cb2("T24 CB2 pulse mode: high at rest", '1');
    rd(0, v);
    chk_cb2("T24 CB2 pulse: no pulse after a read of $0", '1');
    wr(0, x"00");
    chk_cb2("T24 CB2 pulse: low in the cycle after a write of $0", '0');
    wait until rising_edge(Phy2);
    chk_cb2("T24 CB2 pulse: high again one cycle later", '1');
    wr(0, x"00");
    wr(0, x"00");
    chk_cb2("T24 CB2 pulse: low after the second of two writes in a row", '0');
    wait until rising_edge(Phy2);
    chk_cb2("T24 CB2 pulse: high one cycle after the second write", '1');

    wr(12, x"00");
    wr(13, x"7F");

    ----------------------------------------------------------------------------
    -- T25 Timer 2 pulse counting on PB6 (ACR bit 5 = 1)
    --   T2 decrements on each falling edge of PB6, not on Phy2 cycles.
    --   IFR5 is set when the counter goes past zero (N, N-1 .. 0, $FFFF),
    --   i.e. on pulse N + 1, once per T2C-H write; the counter keeps
    --   decrementing on the next pulses.
    -- Each PB6 pulse is 4 cycles low then 4 cycles high, so that it gets
    -- through the input synchroniser.
    ----------------------------------------------------------------------------
    PB_In <= x"FF";
    wr(14, x"7F");
    wr(13, x"7F");
    wr(11, x"20");                       -- T2 counts PB6 pulses
    idle(4);
    wr(8, x"03");
    wr(9, x"00");                        -- N = 3
    idle(20);
    rd_chk("T25 PB6 mode: T2 does not count Phy2 cycles (T2C-L)", 8, x"03");
    rd_chk("T25 PB6 mode: T2C-H after the load", 9, x"00");
    PB_In(6) <= '0';                     -- falling edge: counted
    idle(4);
    rd_chk("T25 PB6 falling edge: counter 3 -> 2", 8, x"02");
    PB_In(6) <= '1';                     -- rising edge: not counted
    idle(4);
    rd_chk("T25 PB6 rising edge not counted", 8, x"02");
    pb6_pulse;
    pb6_pulse;
    rd_chk("T25 counter at zero after N = 3 pulses", 8, x"00");
    rd_chk("T25 IFR5 still clear at zero (N pulses)", 13, x"00", x"20");
    pb6_pulse;
    -- IFR5 and IRQ are checked before reading T2C-L ($8), which clears IFR5
    rd_chk("T25 IFR5 set by pulse N + 1", 13, x"20", x"20");
    wr(14, x"A0");                       -- enable T2
    idle(1);
    chk_bit("T25 IRQ_n low with IFR5 and IER5 set", IRQ_n, '0');
    rd_chk("T25 counter past zero after pulse N + 1 (T2C-H)", 9, x"FF");
    rd_chk("T25 counter past zero after pulse N + 1 (T2C-L)", 8, x"FF");
    wr(14, x"20");                       -- disable T2
    wr(13, x"20");                       -- clear IFR5
    pb6_pulse;
    pb6_pulse;
    pb6_pulse;
    rd_chk("T25 counter keeps counting pulses after zero", 8, x"FC");
    rd_chk("T25 no second IFR5 without a new T2C-H write", 13, x"00", x"20");
    wr(8, x"01");
    wr(9, x"00");                        -- N = 1, re-armed
    rd_chk("T25 T2C-H write clears IFR5 and reloads", 8, x"01");
    pb6_pulse;
    rd_chk("T25 N = 1: IFR5 still clear after 1 pulse", 13, x"00", x"20");
    pb6_pulse;
    rd_chk("T25 N = 1: IFR5 set after 2 pulses", 13, x"20", x"20");
    -- Back to the interval mode: T2 counts Phy2 cycles again
    wr(11, x"00");
    wr(8, x"40");
    wr(9, x"00");
    idle(10);
    rd(8, v);
    pass_fail("T25 ACR bit 5 = 0: T2 counts Phy2 cycles again",
              unsigned(v) < 16#40#, "read $" & to_hstring(v) & ", expected below $40");
    wr(13, x"7F");

    ----------------------------------------------------------------------------
    -- T26 Timer 1 output on PB7 (ACR bit 7 = 1, DDRB bit 7 = 1)
    --   one-shot (ACR 7-6 = 10): PB7 low after the T1C-H write, high at the
    --     time-out, then high for good until the next T1C-H write
    --   free-run (ACR 7-6 = 11): PB7 low after the T1C-H write, inverted at
    --     each time-out: square wave, N + 2 cycles per level
    --   ACR bit 7 = 0: PB7 is a normal port line driven by ORB bit 7
    -- ORB bit 7 is set to 1 so that the timer level (0) differs from it.
    ----------------------------------------------------------------------------
    wr(14, x"7F");
    wr(13, x"7F");
    wr(11, x"00");                       -- T1 one-shot, no PB7 output
    wr(2, x"80");                        -- DDRB bit 7 = 1: PB7 output
    wr(0, x"80");                        -- ORB bit 7 = 1
    chk_pb7("T26 ACR bit 7 = 0: PB7 = ORB bit 7", '1');

    -- One-shot with PB7, N = 16
    wr(11, x"80");
    wr(4, x"10");
    wr(5, x"00");
    t0 := wr_edge;                       -- edge that took the T1C-H write
    chk_pb7("T26 one-shot: PB7 low after the T1C-H write", '0');
    wr(0, x"80");
    chk_pb7("T26 one-shot: ORB bit 7 ignored while T1 drives PB7", '0');
    wait_pb7('1', 40, found, t1);
    pass_fail("T26 one-shot: PB7 back high at the time-out", found, "within 40 cycles");
    if found then
      chk_int("T26 one-shot: PB7 low time from the T1C-H write", t1 - t0, 17, 19);
    end if;
    rd(4, v);                            -- clear IFR6
    wr(7, x"00");                        -- latch high: no effect on PB7
    wait_pb7('0', 70000, found, t1);
    pass_fail("T26 one-shot: PB7 stays high (70000 cycles, counter wraps)",
              not found, "PB7 changes only on a T1C-H write and the first time-out");
    wr(4, x"10");
    wr(5, x"00");
    chk_pb7("T26 one-shot: a new T1C-H write drives PB7 low again", '0');
    wait_pb7('1', 40, found, t1);
    pass_fail("T26 one-shot: PB7 high again after the second time-out", found, "within 40 cycles");

    -- Free-run with PB7, N = 10: square wave, 12 cycles per level
    wr(11, x"C0");
    wr(4, x"0A");
    wr(5, x"00");
    chk_pb7("T26 free-run: PB7 low after the T1C-H write", '0');
    wait_pb7('1', 40, found, t0);
    pass_fail("T26 free-run: PB7 inverted at the first time-out", found, "within 40 cycles");
    if found then
      wait_pb7('0', 40, found, t1);
      if found then
        chk_int("T26 free-run: PB7 high level", t1 - t0, 12, 12);
        wait_pb7('1', 40, found, t0);
        if found then
          chk_int("T26 free-run: PB7 low level", t0 - t1, 12, 12);
        else
          pass_fail("T26 free-run: PB7 low level", false, "no rising edge");
        end if;
      else
        pass_fail("T26 free-run: PB7 high level", false, "no falling edge");
      end if;
    end if;

    -- PB7 back to a port line
    wr(11, x"00");
    chk_pb7("T26 ACR bit 7 cleared: PB7 = ORB bit 7 again", '1');
    wr(0, x"00");
    wr(2, x"00");

    ----------------------------------------------------------------------------
    -- T27 Shift register (SR, $A), mode in ACR bits 4-2
    --   CB2 carries the data, CB1 the clock. An access to $A (read or
    --   write) clears IFR2 and starts 8 shifts; a write also loads the byte.
    --   Writing 1 to IFR bit 2 only clears IFR2.
    --   Shift out: bit 7 first, rotated into bit 0, so the SR holds the
    --   same byte again after 8 shifts. Shift in: the CB2 bit enters bit 0.
    --   After the 8th bit IFR2 is set (not in mode 100); modes 011, 100 and
    --   111 keep shifting, the others stop.
    --   Internal clock (modes 001, 010, 100, 101, 110): CB1 is an output
    --   (CB1_OE = 1, clock on CB1_Out). The bench records CB2_Out, CB1_Out
    --   and IRQ_n on every cycle and looks for the 8 bits, each lasting one
    --   bit time: 2 cycles under Phy2 (CB1 low 1 cycle then high 1 cycle),
    --   2 x (N + 2) cycles under T2 (N = T2 latch low; CB1 low N + 2 cycles
    --   then high N + 2 cycles).
    --   External clock (modes 011, 111): CB1 is an input (CB1_OE = 0) and
    --   the bench makes the CB1 pulses itself.
    --   Test bytes: $B2 = 1011 0010 under Phy2 / T2 (no rotation of it is
    --   found in the CB2 stream, so a wrong bit order fails), $B3 and $4C
    --   with CB1. CB2 is not checked once the shift is over: it may show
    --   the last bit sent or bit 7 of the SR.
    --   Only IER bit 2 is enabled, so IRQ_n low means IFR2 set.
    ----------------------------------------------------------------------------
    wr(14, x"7F");
    wr(13, x"7F");
    wr(12, x"00");                       -- PCR: CB2 input, CB1 negative edge
    CB1    <= '1';
    CB2_In <= '1';
    wr(14, x"84");                       -- enable the SR interrupt (IER bit 2)

    -- Mode 000: plain 8-bit register, no shift, no IFR2
    wr(11, x"00");
    chk_cb1oe("T27 mode 000: CB1 is an input (CB1_OE)", '0');
    wr(10, x"5A");
    idle(20);
    rd_chk("T27 mode 000: SR access sets no IFR2", 13, x"00", x"04");
    rd_chk("T27 mode 000: SR read-back", 10, x"5A");

    -- Mode 110: shift out under Phy2, 2 cycles per bit
    wr(11, x"18");
    chk_cb2oe("T27 mode 110: CB2 driven by the SR (CB2_OE)", '1');
    chk_cb1oe("T27 mode 110: CB1 is the clock output (CB1_OE)", '1');
    wr(10, x"B2");
    rec(60);
    off := find_bits(cb2_s, 60, x"B2", 8, 2, 8);
    pass_fail("T27 mode 110: $B2 on CB2, bit 7 first, 2 cycles per bit", off >= 0,
              "first bit " & integer'image(off + 1) & " cycle(s) after the write, -1 = not found");
    t := first_low(irq_s, 60);
    chk_int("T27 mode 110: IRQ after the 8th bit (cycles from the SR write)", t + 1, 16, 21);
    if t >= 0 then
      pass_fail("T27 mode 110: shifting stops after 8 bits", stable(cb2_s, t + 1, 60),
                "CB2 unchanged after IFR2");
    end if;
    chk_int("T27 mode 110: 8 CB1 pulses, then the clock stops", n_rise(cb1_s, 60), 8, 8);
    pass_fail("T27 mode 110: CB1 low 1 cycle, high 1 cycle", levels_ok(cb1_s, 60, 1),
              "every complete CB1 level lasts 1 cycle");
    chk("T27 mode 110: CB2 taken on the CB1 rising edges = $B2",
        bits_at_rise(cb1_s, cb2_s, 60), x"B2");
    chk_bit("T27 mode 110: CB1 back high when the shift stops", cb1_s(59), '1');
    rd_chk("T27 mode 110: IFR2 set", 13, x"04", x"04");
    rd_chk("T27 mode 110: SR holds $B2 again (bit 7 rotated into bit 0)", 10, x"B2");
    rd_chk("T27 mode 110: SR read clears IFR2", 13, x"00", x"04");
    idle(30);
    rd_chk("T27 mode 110: SR read starts a new shift", 13, x"04", x"04");
    wr(10, x"B2");
    rd_chk("T27 mode 110: SR write clears IFR2", 13, x"00", x"04");
    idle(30);
    rd_chk("T27 mode 110: SR write starts a new shift", 13, x"04", x"04");
    wr(13, x"04");
    idle(30);
    rd_chk("T27 mode 110: IFR write clears IFR2 and starts no shift", 13, x"00", x"04");
    wr(13, x"7F");

    -- Mode 010: shift in under Phy2, 2 cycles per bit
    wr(11, x"08");
    chk_cb2oe("T27 mode 010: CB2 is an input (CB2_OE)", '0');
    chk_cb1oe("T27 mode 010: CB1 is the clock output (CB1_OE)", '1');
    CB2_In <= '1';
    idle(4);
    wr(10, x"00");
    wait_irq(40, found, t1);
    pass_fail("T27 mode 010: IRQ after 8 bits", found, "within 40 cycles");
    if found then
      chk_int("T27 mode 010: IRQ delay from the SR write", t1 - wr_edge, 16, 22);
    end if;
    CB2_In <= '0';                       -- must not enter: the shift has stopped
    idle(30);
    wr(11, x"00");                       -- mode 000: reading $A starts nothing
    rd_chk("T27 mode 010: 8 ones shifted in, then the shift stops", 10, x"FF");
    -- External device clocked by CB1: it puts the next bit on CB2 half a
    -- cycle after each CB1 falling edge. The bit is valid when CB1 rises and
    -- during the following cycle, then the next one replaces it. The CB2
    -- synchroniser is 2 cycles late, so the core must take Sr_CB2(1) 2 or 3
    -- cycles after its own CB1 rising edge; on the edge itself it would get
    -- the previous bit ($59 or $D9 instead of $B3).
    wr(11, x"08");
    CB2_In <= '0';
    idle(4);
    wr(10, x"00");
    clk_old := '1';
    n       := 0;
    for i in 1 to 40 loop
      wait until falling_edge(Phy2);
      if CB1_Out = '0' and clk_old = '1' then
        if n < 8 then
          CB2_In <= bits_of_b3(7 - n);
        end if;
        n := n + 1;
      end if;
      clk_old := CB1_Out;
    end loop;
    wait until rising_edge(Phy2);
    chk_int("T27 mode 010: 8 CB1 pulses, then the clock stops", n, 8, 8);
    wr(11, x"00");
    rd_chk("T27 mode 010: SR = $B3 from a device clocked by CB1", 10, x"B3");
    CB2_In <= '1';
    wr(13, x"7F");

    -- Mode 101: shift out under T2, N = 4: 2 x (4 + 2) = 12 cycles per bit
    wr(8, x"04");                        -- T2 latch low = N
    wr(11, x"14");
    chk_cb2oe("T27 mode 101: CB2 driven by the SR (CB2_OE)", '1');
    chk_cb1oe("T27 mode 101: CB1 is the clock output (CB1_OE)", '1');
    wr(10, x"B2");
    rec(240);
    off := find_bits(cb2_s, 240, x"B2", 8, 12, 36);
    pass_fail("T27 mode 101: $B2 on CB2, bit 7 first, 12 cycles per bit", off >= 0,
              "first bit " & integer'image(off + 1) & " cycle(s) after the write, -1 = not found");
    t := first_low(irq_s, 240);
    chk_int("T27 mode 101: IRQ after the 8th bit (cycles from the SR write)", t + 1, 14 * 6, 17 * 6 + 4);
    if t >= 0 then
      pass_fail("T27 mode 101: shifting stops after 8 bits", stable(cb2_s, t + 1, 240),
                "CB2 unchanged after IFR2");
    end if;
    chk_int("T27 mode 101: 8 CB1 pulses, then the clock stops", n_rise(cb1_s, 240), 8, 8);
    pass_fail("T27 mode 101: CB1 low 6 cycles, high 6 cycles (N + 2)", levels_ok(cb1_s, 240, 6),
              "every complete CB1 level lasts 6 cycles");
    chk("T27 mode 101: CB2 taken on the CB1 rising edges = $B2",
        bits_at_rise(cb1_s, cb2_s, 240), x"B2");
    chk_bit("T27 mode 101: CB1 back high when the shift stops", cb1_s(239), '1');
    rd_chk("T27 mode 101: IFR2 set", 13, x"04", x"04");
    rd_chk("T27 mode 101: SR holds $B2 again", 10, x"B2");
    wr(11, x"00");
    wr(13, x"7F");

    -- Mode 100: free-running shift out under T2, no IFR2
    wr(11, x"10");
    chk_cb1oe("T27 mode 100: CB1 is the clock output (CB1_OE)", '1');
    wr(10, x"B2");
    rec(300);
    off := find_bits(cb2_s, 300, x"B2", 16, 12, 36);
    pass_fail("T27 mode 100: $B2 sent twice in a row (free-run), 12 cycles per bit", off >= 0,
              "first bit " & integer'image(off + 1) & " cycle(s) after the write, -1 = not found");
    t := first_low(irq_s, 300);
    chk_int("T27 mode 100: CB1 keeps running (rising edges in 300 cycles)",
            n_rise(cb1_s, 300), 22, 26);
    pass_fail("T27 mode 100: CB1 low 6 cycles, high 6 cycles (N + 2)", levels_ok(cb1_s, 300, 6),
              "every complete CB1 level lasts 6 cycles");
    pass_fail("T27 mode 100: no IFR2 in free-run", t < 0,
              "first IRQ at sample " & integer'image(t) & ", -1 = none");
    rd_chk("T27 mode 100: IFR2 still clear", 13, x"00", x"04");
    wr(11, x"00");
    wr(13, x"7F");

    -- Mode 001: shift in under T2, N = 10: 24 cycles per bit. The bench
    -- changes CB2 a quarter bit after each bit start, so that the CB1
    -- rising edge falls in the middle of a stable bit.
    wr(8, x"0A");
    wr(11, x"04");
    chk_cb2oe("T27 mode 001: CB2 is an input (CB2_OE)", '0');
    chk_cb1oe("T27 mode 001: CB1 is the clock output (CB1_OE)", '1');
    wr(10, x"00");
    idle(6);
    for k in 0 to 7 loop
      CB2_In <= bits_of_b3(7 - k);
      if k = 7 then
        chk_bit("T27 mode 001: no IFR2 before the 8th bit", IRQ_n, '1');
      end if;
      idle(24);
    end loop;
    wait_irq(40, found, t1);
    pass_fail("T27 mode 001: IRQ after 8 bits", found, "within 40 cycles after the last bit");
    rd_chk("T27 mode 001: IFR2 set", 13, x"04", x"04");
    rd_chk("T27 mode 001: SR = $B3 taken from CB2", 10, x"B3");
    rd_chk("T27 mode 001: SR read clears IFR2", 13, x"00", x"04");
    wr(11, x"00");
    CB2_In <= '1';
    wr(13, x"7F");

    -- Mode 011: shift in under external CB1. The bit counter only counts:
    -- IFR2 every 8 bits, the shift goes on.
    wr(11, x"0C");
    chk_cb2oe("T27 mode 011: CB2 is an input (CB2_OE)", '0');
    chk_cb1oe("T27 mode 011: CB1 is an input, external clock (CB1_OE)", '0');
    rd(10, v);                           -- start, bit counter at 0
    for k in 0 to 6 loop
      cb1_in_bit(bits_of_b3(7 - k));
    end loop;
    chk_bit("T27 mode 011: no IFR2 after 7 bits", IRQ_n, '1');
    cb1_in_bit(bits_of_b3(0));
    rd_chk("T27 mode 011: IFR2 set after 8 bits", 13, x"04", x"04");
    wr(13, x"04");                       -- clear IFR2 without an SR access
    rd_chk("T27 mode 011: IFR write clears IFR2", 13, x"00", x"04");
    for k in 0 to 7 loop
      cb1_in_bit(bits_of_4c(7 - k));
    end loop;
    rd_chk("T27 mode 011: shift goes on, IFR2 again after 8 more bits", 13, x"04", x"04");
    rd_chk("T27 mode 011: SR = $4C, the second byte", 10, x"4C");
    for k in 0 to 6 loop
      cb1_in_bit('1');
    end loop;
    rd_chk("T27 mode 011: SR read restarts the count (7 bits, no IFR2)", 13, x"00", x"04");
    cb1_in_bit('1');
    rd_chk("T27 mode 011: IFR2 on the 8th bit after the SR read", 13, x"04", x"04");
    rd(10, v);                           -- restart the bit counter
    for k in 0 to 7 loop
      cb1_in_bit_short(bits_of_b3(7 - k));
    end loop;
    rd_chk("T27 mode 011: CB2 delayed like CB1 (CB2 changes 1 cycle after the edge)", 10, x"B3");
    wr(11, x"00");
    CB2_In <= '1';
    wr(13, x"7F");

    -- Mode 111: shift out under external CB1, IFR2 every 8 bits, the shift
    -- goes on
    wr(11, x"1C");
    chk_cb2oe("T27 mode 111: CB2 driven by the SR (CB2_OE)", '1');
    chk_cb1oe("T27 mode 111: CB1 is an input, external clock (CB1_OE)", '0');
    wr(10, x"B3");
    idle(4);
    for k in 0 to 7 loop
      cb1_out_bit(bits(7 - k));
      if k = 6 then
        chk_bit("T27 mode 111: no IFR2 after 7 bits", IRQ_n, '1');
      end if;
    end loop;
    chk("T27 mode 111: $B3 on CB2, bit 7 first", bits, x"B3");
    rd_chk("T27 mode 111: IFR2 set after 8 bits", 13, x"04", x"04");
    wr(13, x"04");
    for k in 0 to 7 loop
      cb1_out_bit(bits(7 - k));
    end loop;
    chk("T27 mode 111: shift goes on, $B3 sent again (rotation)", bits, x"B3");
    rd_chk("T27 mode 111: IFR2 again after 8 more bits", 13, x"04", x"04");
    wr(11, x"00");
    wr(13, x"7F");
    wr(14, x"7F");

    ----------------------------------------------------------------------------
    report "==== tb_via: " & integer'image(nerr) & " failed check(s) out of " &
           integer'image(nchk) & " ====";
    Done <= true;
    wait;
  end process;

end sim;
