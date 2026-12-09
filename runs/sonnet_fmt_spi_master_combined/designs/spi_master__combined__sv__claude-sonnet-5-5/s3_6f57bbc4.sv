module spi_fifo4 (
    input  logic       clk_i,
    input  logic       rst_i,
    input  logic       clr,
    input  logic       push,
    input  logic       pop,
    input  logic [7:0] din,
    output logic [7:0] dout,
    output logic       full,
    output logic       empty
);
    logic [7:0] mem [0:3];
    logic [1:0] wptr, rptr;
    logic [2:0] count;

    assign full  = (count == 3'd4);
    assign empty = (count == 3'd0);
    assign dout  = mem[rptr];

    logic do_push, do_pop;
    assign do_push = push & ~full;
    assign do_pop  = pop & ~empty;

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            wptr  <= 2'd0;
            rptr  <= 2'd0;
            count <= 3'd0;
        end else if (clr) begin
            wptr  <= 2'd0;
            rptr  <= 2'd0;
            count <= 3'd0;
        end else begin
            if (do_push) begin
                mem[wptr] <= din;
                wptr      <= wptr + 2'd1;
            end
            if (do_pop) rptr <= rptr + 2'd1;
            if (do_push && !do_pop) count <= count + 3'd1;
            else if (!do_push && do_pop) count <= count - 3'd1;
        end
    end
endmodule

module spi_master (
    input  logic       clk_i,   // system clock
    input  logic       rst_i,   // active-LOW asynchronous reset
    input  logic       cyc_i,   // bus cycle valid
    input  logic       stb_i,   // bus strobe
    input  logic [1:0] adr_i,   // register address
    input  logic       we_i,    // 1 = write, 0 = read
    input  logic [7:0] dat_i,   // write data
    output logic [7:0] dat_o,   // read data
    output logic       ack_o,   // bus acknowledge
    output logic       inta_o,  // interrupt request
    output logic       sck_o,   // SPI clock
    output logic       mosi_o,  // SPI data out (master out, slave in)
    input  logic       miso_i   // SPI data in (master in, slave out)
);
    typedef enum logic [0:0] {S_IDLE = 1'b0, S_RUN = 1'b1} state_t;

    state_t      state;
    logic [7:0]  spcr, sper;
    logic        spif, wcol;
    logic [1:0]  txcnt;
    logic [10:0] cnt, hm1;
    logic [4:0]  ecnt;
    logic        clk_act;
    logic [7:0]  tx_sh, rx_sh;

    logic spe, cpol, cpha;
    assign spe  = spcr[6];
    assign cpol = spcr[3];
    assign cpha = spcr[2];

    logic acc;
    assign acc = cyc_i & stb_i & ~ack_o;

    // FIFOs
    logic       wf_full, wf_empty, rf_full, rf_empty;
    logic [7:0] wf_dout, rf_dout;
    logic       wf_push, wf_pop, rf_push, rf_pop;
    logic       tick;

    assign tick = (cnt == hm1);

    assign wf_push = acc & we_i & (adr_i == 2'd2) & spe;
    assign wf_pop  = (state == S_IDLE) & spe & ~wf_empty;
    assign rf_pop  = acc & ~we_i & (adr_i == 2'd2);
    assign rf_push = spe & (state == S_RUN) & tick & (ecnt == 5'd16);

    spi_fifo4 u_wf (
        .clk_i(clk_i), .rst_i(rst_i), .clr(~spe),
        .push(wf_push), .pop(wf_pop), .din(dat_i),
        .dout(wf_dout), .full(wf_full), .empty(wf_empty)
    );

    spi_fifo4 u_rf (
        .clk_i(clk_i), .rst_i(rst_i), .clr(~spe),
        .push(rf_push), .pop(rf_pop), .din(rx_sh),
        .dout(rf_dout), .full(rf_full), .empty(rf_empty)
    );

    // half period minus one
    always_comb begin
        case ({sper[1:0], spcr[1:0]})
            4'b0000: hm1 = 11'd0;
            4'b0001: hm1 = 11'd1;
            4'b0010: hm1 = 11'd3;
            4'b0011: hm1 = 11'd15;
            4'b0100: hm1 = 11'd31;
            4'b0101: hm1 = 11'd7;
            4'b0110: hm1 = 11'd63;
            4'b0111: hm1 = 11'd127;
            4'b1000: hm1 = 11'd255;
            4'b1001: hm1 = 11'd511;
            4'b1010: hm1 = 11'd1023;
            4'b1011: hm1 = 11'd2047;
            default: hm1 = 11'd0;
        endcase
    end

    logic [7:0] rdata;
    always_comb begin
        case (adr_i)
            2'd0: rdata = {spcr[7:5], 1'b1, spcr[3:0]};
            2'd1: rdata = {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
            2'd2: rdata = rf_dout;
            default: rdata = sper;
        endcase
    end

    assign sck_o  = spe ? (cpol ^ clk_act) : 1'b0;
    assign mosi_o = tx_sh[7];
    assign inta_o = spif & spcr[7];

    logic lead;
    assign lead = ~ecnt[0];

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            ack_o   <= 1'b0;
            dat_o   <= 8'h00;
            spcr    <= 8'h10;
            sper    <= 8'h00;
            spif    <= 1'b0;
            wcol    <= 1'b0;
            txcnt   <= 2'd0;
            cnt     <= 11'd0;
            ecnt    <= 5'd0;
            clk_act <= 1'b0;
            tx_sh   <= 8'h00;
            rx_sh   <= 8'h00;
            state   <= S_IDLE;
        end else begin
            ack_o <= acc;
            if (acc) begin
                dat_o <= rdata;
                if (we_i) begin
                    if (adr_i == 2'd0) spcr <= dat_i;
                    if (adr_i == 2'd3) sper <= dat_i;
                end
            end

            if (!spe) begin
                spif    <= 1'b0;
                wcol    <= 1'b0;
                txcnt   <= 2'd0;
                state   <= S_IDLE;
                clk_act <= 1'b0;
                cnt     <= 11'd0;
                ecnt    <= 5'd0;
            end else begin
                if (acc && we_i && adr_i == 2'd1) begin
                    if (dat_i[7]) spif <= 1'b0;
                    if (dat_i[6]) wcol <= 1'b0;
                end
                if (acc && we_i && adr_i == 2'd2 && wf_full) wcol <= 1'b1;

                case (state)
                    S_IDLE: begin
                        cnt     <= 11'd0;
                        ecnt    <= 5'd0;
                        clk_act <= 1'b0;
                        if (!wf_empty) begin
                            tx_sh <= wf_dout;
                            state <= S_RUN;
                        end
                    end
                    S_RUN: begin
                        if (tick) begin
                            cnt <= 11'd0;
                            if (ecnt == 5'd16) begin
                                state <= S_IDLE;
                                if (txcnt == sper[7:6]) begin
                                    spif  <= 1'b1;
                                    txcnt <= 2'd0;
                                end else begin
                                    txcnt <= txcnt + 2'd1;
                                end
                            end else begin
                                clk_act <= ~clk_act;
                                ecnt    <= ecnt + 5'd1;
                                if (cpha ? ~lead : lead)
                                    rx_sh <= {rx_sh[6:0], miso_i};
                                if (cpha) begin
                                    if (lead && ecnt != 5'd0)
                                        tx_sh <= {tx_sh[6:0], 1'b0};
                                end else begin
                                    if (!lead && ecnt != 5'd15)
                                        tx_sh <= {tx_sh[6:0], 1'b0};
                                end
                            end
                        end else begin
                            cnt <= cnt + 11'd1;
                        end
                    end
                    default: state <= S_IDLE;
                endcase
            end
        end
    end
endmodule
