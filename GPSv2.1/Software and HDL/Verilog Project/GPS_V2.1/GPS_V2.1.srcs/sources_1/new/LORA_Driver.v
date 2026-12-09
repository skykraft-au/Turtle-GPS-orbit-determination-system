`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company:         Skykraft
// Engineer:        Dino Colling
// 
// Create Date:     17.11.2026 12:00:00
// Design Name: 
// Module Name:     LORA_Driver
// Project Name:    Turtle GPS
// Target Devices: 
// Tool Versions: 
// Description:     Wrapper module for LoRa config and transmission
// 
// Dependencies:    LORA_Config, LORA_tx (rewritten version with MISO / DIO0 inputs)
// 
// Revision:
// Revision 1.00 - Turtle GPS v2.1
// Revision 1.01 - LORA_tx now gets MISO and DIO0 and its debug outputs are brought out as
//                 mark_debug wires; ports of this module are unchanged
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////


module LORA_Driver #(
        // 1 = LORA_tx waits for TxDone on the DIO0 pin (needs DIO0 routed to this module)
        // 0 = LORA_tx polls RegIrqFlags over SPI (only needs LORA_MISO)
        parameter           TXDONE_FROM_DIO0    = 1
    )(
        input wire          clk,
        input wire          LORA_CONFIG_BEGIN,
        input wire          reset,
        input wire          SPI_Tick,
        input wire          tx_start,
        input wire [7:0]    packet_byte,
        input wire          LORA_MISO,
        input wire          DIO0,
        output wire         tx_initialised,
        output wire         LORA_SDATA,
        output wire         LORA_SCLK,
        output wire         LORA_CSN,
        output wire         LORA_RESET,
        output wire         tx_done
    );
    

    //--------------------------------------------------------------------------------------------------
    //  Wires
    //--------------------------------------------------------------------------------------------------

    wire    SDATA_config;
    wire    SCLK_en_config;
    wire    CSN_config;
    
    wire    SDATA_tx;
    wire    SCLK_en_tx;
    wire    CSN_tx;

    //Debug outputs of LORA_tx. mark_debug keeps these nets for the Vivado ILA ("Set Up Debug");
    //delete the attributes if you do not need them.
    (* mark_debug = "true" *) wire [7:0]    tx_dbg_opmode;      //last RegOpMode value read
    (* mark_debug = "true" *) wire [7:0]    tx_dbg_irq;         //last RegIrqFlags value seen
    (* mark_debug = "true" *) wire [7:0]    tx_dbg_fail_count;  //failed TX starts / timeouts since power-up
    (* mark_debug = "true" *) wire          tx_dbg_tx_fail;     //last packet was abandoned
    (* mark_debug = "true" *) wire          tx_dbg_cfg_fail;    //a register would not hold its value
    (* mark_debug = "true" *) wire [5:0]    tx_dbg_state;       //LORA_tx sequencer state

    //SPI bus and DIO signals brought out for the ILA
    (* mark_debug = "true" *) wire          dbg_sclk;
    (* mark_debug = "true" *) wire          dbg_csn;
    (* mark_debug = "true" *) wire          dbg_mosi;
    (* mark_debug = "true" *) wire          dbg_miso;
    (* mark_debug = "true" *) wire          dbg_dio0;
    

    //--------------------------------------------------------------------------------------------------
    //  Instantiation
    //--------------------------------------------------------------------------------------------------

    LORA_Config LORA_CONFIG (
        .clk(clk),
        .SPI_Tick(SPI_Tick),
        .LORA_CONFIG_BEGIN(LORA_CONFIG_BEGIN),
        .CSN(CSN_config),
        .SDATA(SDATA_config),
        .SCLK_en_config(SCLK_en_config),
        .reset(reset)
    );
    
    LORA_tx #(
        .TXDONE_FROM_DIO0(TXDONE_FROM_DIO0)
    ) LORA_TX (
        .clk(clk),
        .SPI_Tick(SPI_Tick),
        .tx_start(tx_start),
        .packet_byte(packet_byte),
        .MISO(LORA_MISO),
        .DIO0(DIO0),
        .tx_initialised(tx_initialised),
        .CSN(CSN_tx),
        .SDATA(SDATA_tx),
        .SCLK_en_tx(SCLK_en_tx),
        .tx_done(tx_done),
        .dbg_opmode(tx_dbg_opmode),
        .dbg_irq(tx_dbg_irq),
        .dbg_fail_count(tx_dbg_fail_count),
        .dbg_tx_fail(tx_dbg_tx_fail),
        .dbg_cfg_fail(tx_dbg_cfg_fail),
        .dbg_state(tx_dbg_state)
    );
    

    //--------------------------------------------------------------------------------------------------
    //  Assignment
    //--------------------------------------------------------------------------------------------------

    assign dbg_sclk     = ((!SCLK_en_tx)|(!SCLK_en_config))? SPI_Tick:1'b0;
    assign dbg_csn      = !((!CSN_tx) | (!CSN_config));
    assign dbg_mosi     = ((SDATA_tx) | (SDATA_config));
    assign dbg_miso     = LORA_MISO;
    assign dbg_dio0     = DIO0;

    assign LORA_SCLK    = dbg_sclk;
    assign LORA_CSN     = dbg_csn;
    assign LORA_SDATA   = dbg_mosi;
    assign LORA_RESET   = 1;


endmodule