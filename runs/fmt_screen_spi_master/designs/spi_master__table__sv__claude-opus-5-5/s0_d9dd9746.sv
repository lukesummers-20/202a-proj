module spi_fifo4 (
    input  logic       clk_i,
    input  logic       rst_i,
    input  logic       clr,
    input  logic       we,
    input  logic       re,
    input  logic [7:0] din,
    output logic [7:0] dout,
    output logic       full,
    output logic       empty
);
    logic [7:0] mem [0:3];
    logic [1:0] wp, rp;
    logic [2:0] cnt;

    assign dout  = mem[rp];
    assign full  = (cnt == 3'd4);
    assign empty = (cnt == 3'd0);

    always_ff @(posedge clk_i) begin
        if (we && !full) mem[wp] <= din;
    end

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            wp  <= '0;
            rp  <= '0;
            cnt <= '0;
        end else if (clr) begin
            wp  <= '0;
            rp  <= '0;
            cnt <= '0;
        end else begin
            logic do_w, do_r;
            do_w = we && !full;
            do_r = re && !empty;
            if (do_w) wp <= wp + 2'd1;
            if (do_r) rp <= rp + 2'd1;
            if (do_w && !do_r)      cnt <= cnt + 3'd1;
            else if (!do_w && do_r) cnt <= cnt - 3'd1;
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

    typedef enum logic [1:0] {S_IDLE, S_XFER, S_DONE} state_t;

    typedef struct packed {
        logic       spie;
        logic       spe;
        logic       rsv;
        logic       mstr;
        logic       cpol;
        logic       cpha;
        logic [1:0] spr;
    } spcr_t;

    spcr_t      spcr;
    logic [7:0] sper;
    logic       spif, wcol;

    state_t      state;
    logic [10:0] cnt;
    logic [10:0] reload;
    logic [3:0]  ecnt;
    logic [1:0]  tcnt;
    logic [7:0]  treg, rreg;
    logic        sck_r;

    logic acc, acc_en;
    logic wf_we, wf_re, wf_full, wf_empty;
    logic rf_we, rf_re, rf_full, rf_empty;
    logic [7:0] wf_dout, rf_dout;
    logic spe;
    logic [7:0] spsr;
    logic [1:0] icnt;

    assign spe  = spcr.spe;
    assign icnt = sper[7:6];
    assign acc    = cyc_i & stb_i;
    assign acc_en = acc & ~ack_o;

    assign spsr = {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};

    assign wf_we = acc_en & we_i & (adr_i == 2'd2) & spe & ~wf_full;
    assign rf_re = acc_en & ~we_i & (adr_i == 2'd2);
    assign wf_re = spe & (state == S_IDLE) & ~wf_empty;
    assign rf_we = spe & (state == S_DONE);

    spi_fifo4 u_wf (
        .clk_i(clk_i), .rst_i(rst_i), .clr(~spe),
        .we(wf_we), .re(wf_re), .din(dat_i),
        .dout(wf_dout), .full(wf_full), .empty(wf_empty)
    );

    spi_fifo4 u_rf (
        .clk_i(clk_i), .rst_i(rst_i), .clr(~spe),
        .we(rf_we), .re(rf_re), .din(rreg),
        .dout(rf_dout), .full(rf_full), .empty(rf_empty)
    );

    // half-period reload value
    always_comb begin
        case ({sper[1:0], spcr.spr})
            4'b0000: reload = 11'd0;
            4'b0001: reload = 11'd1;
            4'b0010: reload = 11'd3;
            4'b0011: reload = 11'd15;
            4'b0100: reload = 11'd31;
            4'b0101: reload = 11'd7;
            4'b0110: reload = 11'd63;
            4'b0111: reload = 11'd127;
            4'b1000: reload = 11'd255;
            4'b1001: reload = 11'd511;
            4'b1010: reload = 11'd1023;
            default: reload = 11'd2047;
        endcase
    end

    // bus interface and registers
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            ack_o <= 1'b0;
            dat_o <= 8'h00;
            spcr  <= 8'h10;
            sper  <= 8'h00;
        end else begin
            ack_o <= acc & ~ack_o;
            if (acc_en) begin
                if (we_i) begin
                    case (adr_i)
                        2'd0: spcr <= dat_i | 8'h10;
                        2'd3: sper <= dat_i;
                        default: ;
                    endcase
                end else begin
                    case (adr_i)
                        2'd0: dat_o <= spcr;
                        2'd1: dat_o <= spsr;
                        2'd2: dat_o <= rf_dout;
                        default: dat_o <= sper;
                    endcase
                end
            end
        end
    end

    // flags and interrupt
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spif   <= 1'b0;
            wcol   <= 1'b0;
            inta_o <= 1'b0;
        end else begin
            inta_o <= spif & spcr.spie;
            if (!spe) begin
                spif <= 1'b0;
                wcol <= 1'b0;
            end else begin
                if (acc_en && we_i && adr_i == 2'd1) begin
                    if (dat_i[7]) spif <= 1'b0;
                    if (dat_i[6]) wcol <= 1'b0;
                end
                if (state == S_DONE && tcnt == icnt) spif <= 1'b1;
                if (acc_en && we_i && adr_i == 2'd2 && wf_full) wcol <= 1'b1;
            end
        end
    end

    // transfer engine
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            state <= S_IDLE;
            cnt   <= '0;
            ecnt  <= '0;
            tcnt  <= '0;
            treg  <= '0;
            rreg  <= '0;
            sck_r <= 1'b0;
        end else if (!spe) begin
            state <= S_IDLE;
            ecnt  <= '0;
            tcnt  <= '0;
            sck_r <= 1'b0;
        end else begin
            case (state)
                S_IDLE: begin
                    sck_r <= spcr.cpol;
                    if (!wf_empty) begin
                        treg  <= wf_dout;
                        cnt   <= reload;
                        ecnt  <= '0;
                        state <= S_XFER;
                    end
                end
                S_XFER: begin
                    if (cnt == 11'd0) begin
                        cnt   <= reload;
                        sck_r <= ~sck_r;
                        ecnt  <= ecnt + 4'd1;
                        if (!ecnt[0]) begin
                            // leading edge
                            if (!spcr.cpha) rreg <= {rreg[6:0], miso_i};
                            else if (ecnt != 4'd0) treg <= {treg[6:0], 1'b0};
                        end else begin
                            // trailing edge
                            if (spcr.cpha) rreg <= {rreg[6:0], miso_i};
                            else if (ecnt != 4'd15) treg <= {treg[6:0], 1'b0};
                        end
                        if (ecnt == 4'd15) state <= S_DONE;
                    end else begin
                        cnt <= cnt - 11'd1;
                    end
                end
                S_DONE: begin
                    if (tcnt == icnt) tcnt <= '0;
                    else              tcnt <= tcnt + 2'd1;
                    state <= S_IDLE;
                end
                default: state <= S_IDLE;
            endcase
        end
    end

    assign sck_o  = sck_r;
    assign mosi_o = treg[7];

endmodule
