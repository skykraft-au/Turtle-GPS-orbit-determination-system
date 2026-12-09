`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company:         Skykraft
// Engineer:        Dino Colling
//
// Create Date:     17.11.2026 12:00:00
// Module Name:     LORA_Config
// Project Name:    Turtle GPS
// Description:     Configures the SX1276 when triggered, using a state-machine SPI writer.
//
// Revision:
// Revision 1.00 - Turtle GPS v2.1
// Revision 1.01 - TEST BUILD for the supply-voltage-dependent TX failure
//   * Delay between every register write is now GAP_TICKS (was fixed at 800 ticks)
//   * WRITE_REPEATS: write each register N times (redundancy test)
//   * USE_TCXO_INPUT: sets RegTcxo.TcxoInputOn (0x4B = 0x19) for the external TCXO
//   * DIO4_PLL_LOCK: maps DIO4 to PllLock (RegDioMapping2) as a no-readback lock indicator
//   * PA_HIGH_POWER: 1 = +20 dBm (as before), 0 = ~+2 dBm (supply-current test)
//   * Removed the stray write of 0x00 to address 0x24 while in FSK mode. In FSK
//     mode 0x24 is RegOsc, and 0x00 turns on a 32 MHz CLKOUT. (In LoRa mode 0x24 is
//     RegHopPeriod, which is still written to 0x00 later.)
//   * State machine now runs from clk using an edge-detect of SPI_Tick instead of
//     using negedge SPI_Tick as a clock. Wire-level SPI timing is unchanged.
//   * New CONFIG_DONE output (optional - can be left unconnected)
// Revision 1.02 - Added test parameters PA_LOW_OUTPUT_POWER, OCP_REG and FRF_WORD
// Revision 1.03 - Added FINAL_OPMODE: RegOpMode value written as the very last register
// Revision 1.04 - Added PA_USE_RFO: transmit through the unused RFO_LF PA instead of PA_BOOST (diagnostic)
//////////////////////////////////////////////////////////////////////////////////

module LORA_Config #(
        // Number of SPI_Tick periods between register writes (and before the first one).
        // 50 ticks x 2 us (SPI_Tick at 500 kHz) = 100 us. Max 65535.
        parameter GAP_TICKS             = 50,
        // Number of times each register is written (1 = normal, 3 = redundancy test)
        parameter WRITE_REPEATS         = 1,
        // 1 = tell the SX1276 a clipped-sine TCXO is on XTA (RegTcxo = 0x19), 0 = chip default (0x09)
        parameter USE_TCXO_INPUT        = 1,
        // 1 = DIO4 outputs PllLock, 0 = chip default (CadDetected)
        parameter DIO4_PLL_LOCK         = 1,
        // 1 = +20 dBm on PA_BOOST (PaDac 0x87), 0 = reduced power (PaDac 0x84)
        parameter PA_HIGH_POWER         = 0,
        // OutputPower field (0-15) used when PA_HIGH_POWER = 0. On PA_BOOST, Pout = 2 + value dBm
        // (0 = +2 dBm, 8 = +10 dBm, 15 = +17 dBm)
        parameter PA_LOW_OUTPUT_POWER   = 15,
        // DIAGNOSTIC: 1 = select the RFO PA (RegPaConfig PaSelect = 0, PaDac 0x84) so PA_BOOST and its
        // network are idle. RFO_LF is NOT connected to the antenna on this board (only R28 100k to GND),
        // so no RF reaches the MMCX; watch DIO0 (TxDone), DIO4, DIO5 and supply current instead.
        // Keep PA_LOW_OUTPUT_POWER small (0 = about 0 dBm on RFO).
        parameter PA_USE_RFO            = 0,
        // RegOcp value: 0x36 = on, 190 mA (original); 0x3B = on, 240 mA (maximum)
        parameter OCP_REG               = 8'h0B,
        // Carrier frequency word = f_MHz x 16384 (61.035 Hz steps).
        // 0x6C4000 = 433 MHz, 0x668000 = 410 MHz, 0x644000 = 401 MHz
        parameter FRF_WORD              = 24'h6C4000,
        // RegOpMode value written LAST, after every other register and the IRQ clear.
        // 8'h89 = LoRa standby (normal). For PLL tests: 8'h8A = FSTx, 8'h8C = FSRx, 8'h8D = RX continuous.
        // For those tests keep the TX module idle afterwards (use CONFIG_DONE) so nothing else writes to the chip.
        parameter FINAL_OPMODE          = 8'h89
    )(
        input wire      clk,
        input wire      SPI_Tick,
        input wire      LORA_CONFIG_BEGIN,   //Trigger for Module
        input wire      reset,
        output wire     CSN,
        output wire     SDATA,
        output wire     SCLK_en_config,      //1 = SCLK gated off, 0 = SCLK running
        output wire     CONFIG_DONE          //High once every register has been written
    );


    //--------------------------------------------------------------------------------------------------
    //  States
    //--------------------------------------------------------------------------------------------------

    localparam [1:0]    idle    = 2'b00,    //Waits GAP_TICKS before each write
                        start   = 2'b01,    //Write bit and Address
                        data    = 2'b10,    //Data bits
                        stop    = 2'b11;    //Stop bits and CSN release

    localparam          NUM_REGS = 28;
    localparam          LAST_IDX = NUM_REGS - 1;


    //--------------------------------------------------------------------------------------------------
    //  Registers and Variables
    //--------------------------------------------------------------------------------------------------

    reg [1:0]   state       = idle;
    reg         CSN_reg     = 1'b1;
    reg         SDATA_reg   = 1'b0;
    reg         SCLK_en     = 1'b1;
    reg [15:0]  cnt         = 16'd0;    //Bit counter / gap counter (was 'bit', a reserved word in SystemVerilog)
    reg [4:0]   idx         = 5'd0;     //Index of register currently being written
    reg [3:0]   rep         = 4'd0;     //Repeat counter for WRITE_REPEATS
    reg         fin         = 1'b0;     //Last write has been issued, waiting out the final gap
    reg         done        = 1'b0;

    reg [6:0]   address_memory  [0:NUM_REGS-1];
    reg [7:0]   data_memory     [0:NUM_REGS-1];

    wire [6:0]  address     = address_memory[idx];
    wire [7:0]  data_bits   = data_memory[idx];

    //Detect the falling edge of SPI_Tick in the clk domain (clk must be much faster than SPI_Tick)
    reg         SPI_Tick_d  = 1'b0;
    wire        tick_fall   = SPI_Tick_d & ~SPI_Tick;

    always @(posedge clk)
        SPI_Tick_d <= SPI_Tick;


    //--------------------------------------------------------------------------------------------------
    //  Initialisation of the register table
    //--------------------------------------------------------------------------------------------------

    initial
    begin
        // --- Mode sequence: LongRangeMode may only be changed in Sleep ---
        address_memory[0]   = 7'h01;    data_memory[0]  = 8'h08;    // Sleep, FSK/OOK, low-frequency band
        address_memory[1]   = 7'h01;    data_memory[1]  = 8'h88;    // Sleep, LoRa,    low-frequency band
        address_memory[2]   = 7'h01;    data_memory[2]  = 8'h89;    // Standby, LoRa,  low-frequency band

        // --- Reference clock ---
        address_memory[3]   = 7'h4B;    data_memory[3]  = USE_TCXO_INPUT ? 8'h19 : 8'h09;   // RegTcxo: TcxoInputOn

        // --- Carrier frequency: FRF_WORD x 61.035 Hz ---
        address_memory[4]   = 7'h06;    data_memory[4]  = FRF_WORD[23:16];    // RegFrfMsb
        address_memory[5]   = 7'h07;    data_memory[5]  = FRF_WORD[15:8];     // RegFrfMid
        address_memory[6]   = 7'h08;    data_memory[6]  = FRF_WORD[7:0];      // RegFrfLsb

        // --- Power amplifier ---
        address_memory[7]   = 7'h09;    data_memory[7]  = PA_USE_RFO ? {4'h7, PA_LOW_OUTPUT_POWER[3:0]} : (PA_HIGH_POWER ? 8'hFF : {4'h8, PA_LOW_OUTPUT_POWER[3:0]});    // RegPaConfig: PA_BOOST (or RFO if PA_USE_RFO), OutputPower
        address_memory[8]   = 7'h4D;    data_memory[8]  = (PA_HIGH_POWER && !PA_USE_RFO) ? 8'h87 : 8'h84;    // RegPaDac: 0x87 = +20 dBm mode
        address_memory[9]   = 7'h0B;    data_memory[9]  = OCP_REG;    // RegOcp (see OCP_REG)

        // --- LNA, FIFO ---
        address_memory[10]  = 7'h0C;    data_memory[10] = 8'h23;    // RegLna
        address_memory[11]  = 7'h0D;    data_memory[11] = 8'h00;    // RegFifoAddrPtr
        address_memory[12]  = 7'h0E;    data_memory[12] = 8'h00;    // RegFifoTxBaseAddr

        // --- Modem ---
        address_memory[13]  = 7'h1D;    data_memory[13] = 8'h96;    // RegModemConfig1: BW 500 kHz, CR 4/7, explicit header
        address_memory[14]  = 7'h1E;    data_memory[14] = 8'h84;    // RegModemConfig2: SF8, CRC on
        address_memory[15]  = 7'h20;    data_memory[15] = 8'h00;    // RegPreambleMsb
        address_memory[16]  = 7'h21;    data_memory[16] = 8'h20;    // RegPreambleLsb: 32 symbols
        address_memory[17]  = 7'h22;    data_memory[17] = 8'h40;    // RegPayloadLength: 64 bytes
        address_memory[18]  = 7'h24;    data_memory[18] = 8'h00;    // RegHopPeriod (LoRa mode): FHSS off
        address_memory[19]  = 7'h26;    data_memory[19] = 8'h04;    // RegModemConfig3: AGC auto on
        address_memory[20]  = 7'h31;    data_memory[20] = 8'hC3;    // RegDetectOptimize (SF7-SF12)
        address_memory[21]  = 7'h37;    data_memory[21] = 8'h0A;    // RegDetectionThreshold (SF7-SF12)
        address_memory[22]  = 7'h39;    data_memory[22] = 8'h12;    // RegSyncWord
        address_memory[23]  = 7'h3B;    data_memory[23] = 8'h1D;    // RegImageCal (chip default)

        // --- DIO mapping ---
        address_memory[24]  = 7'h40;    data_memory[24] = 8'h40;    // RegDioMapping1: DIO0 = TxDone (DIO1 RxTimeout, DIO2 FhssChangeChannel, DIO3 CadDone)
        address_memory[25]  = 7'h41;    data_memory[25] = DIO4_PLL_LOCK ? 8'h40 : 8'h00;    // RegDioMapping2: DIO4 = PllLock, DIO5 = ModeReady

        // --- Clear IRQ flags ---
        address_memory[26]  = 7'h12;    data_memory[26] = 8'hFF;    // RegIrqFlags

        // --- Final operating mode (normal = standby; FSTx/FSRx/RX for PLL tests) ---
        address_memory[27]  = 7'h01;    data_memory[27] = FINAL_OPMODE;    // RegOpMode
    end


    //--------------------------------------------------------------------------------------------------
    //  State machine (advances once per falling edge of SPI_Tick)
    //--------------------------------------------------------------------------------------------------

    always @(posedge clk or posedge reset)
    begin
        if (reset)
        begin
            state       <= idle;
            CSN_reg     <= 1'b1;
            SDATA_reg   <= 1'b0;
            SCLK_en     <= 1'b1;
            cnt         <= 16'd0;
            idx         <= 5'd0;
            rep         <= 4'd0;
            fin         <= 1'b0;
            done        <= 1'b0;
        end
        else if (tick_fall)
        begin
            case (state)

                idle:
                begin
                    CSN_reg     <= 1'b1;
                    SCLK_en     <= 1'b1;
                    SDATA_reg   <= 1'b0;
                    if (LORA_CONFIG_BEGIN && !done)
                    begin
                        if (cnt < GAP_TICKS)
                            cnt <= cnt + 1'b1;
                        else
                        begin
                            cnt <= 16'd0;
                            if (fin)
                                done  <= 1'b1;     //Final gap elapsed, configuration complete
                            else
                                state <= start;
                        end
                    end
                end

                start:
                begin
                    CSN_reg     <= 1'b0;           //CSN low and clock enabled together, as before
                    SCLK_en     <= 1'b0;
                    if (cnt == 0)
                    begin                          //Write bit
                        SDATA_reg   <= 1'b1;
                        cnt         <= cnt + 1'b1;
                    end
                    else if (cnt < 7)
                    begin                          //Address bits 6..1
                        SDATA_reg   <= address[7 - cnt];
                        cnt         <= cnt + 1'b1;
                    end
                    else
                    begin                          //Address bit 0, then data
                        SDATA_reg   <= address[0];
                        cnt         <= 16'd0;
                        state       <= data;
                    end
                end

                data:
                begin
                    if (cnt < 7)
                    begin                          //Data bits 7..1
                        SDATA_reg   <= data_bits[7 - cnt];
                        cnt         <= cnt + 1'b1;
                    end
                    else
                    begin                          //Data bit 0, then stop
                        SDATA_reg   <= data_bits[0];
                        cnt         <= 16'd0;
                        state       <= stop;
                    end
                end

                stop:
                begin
                    SCLK_en     <= 1'b1;           //Clock gated off after the 16th bit
                    SDATA_reg   <= 1'b0;
                    if (cnt == 1)
                    begin
                        CSN_reg <= 1'b1;           //CSN released one tick after the clock stops
                        cnt     <= 16'd0;
                        state   <= idle;
                        if ((rep + 1) < WRITE_REPEATS)
                            rep <= rep + 1'b1;     //Write the same register again
                        else
                        begin
                            rep <= 4'd0;
                            if (idx == LAST_IDX)
                                fin <= 1'b1;
                            else
                                idx <= idx + 1'b1;
                        end
                    end
                    else
                        cnt <= cnt + 1'b1;
                end

            endcase
        end
    end


    //--------------------------------------------------------------------------------------------------
    //  Assignment
    //--------------------------------------------------------------------------------------------------

    assign CSN              = CSN_reg;
    assign SDATA            = SDATA_reg;
    assign SCLK_en_config   = SCLK_en;
    assign CONFIG_DONE      = done;

endmodule