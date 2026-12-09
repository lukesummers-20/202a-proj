module spi_fifo4 (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       clr,
    input  logic       push,
    input  logic       pop,
    input  logic [7:0] din,
    output logic [7:0] dout,
    output logic       full,
    output logic       empty
);
    logic [7:0] mem [0:3];
    logic [1:0] wp, rp;
    logic [2:0] cnt;

    assign full  = (cnt == 3'd4);
    assign empty = (cnt == 3'd0);
    assign dout  = mem[rp];

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wp  <= 2'd0;
            rp  <= 2'd0;
            cnt <= 3'd0;
            for (int i = 0; i < 4; i++) mem[i] <= 8'h00;
        end else if (clr) begin
            wp  <= 2'd0;
            rp  <= 2'd0;
            cnt <= 3'd0;
        end else begin
            if (push && !full) begin
                mem[wp] <= din;
                wp <= wp + 2'd1;
            end
            if (pop && !empty)
                rp <= rp + 2'd1;
            case ({push && !full, pop && !empty})
                2'b10:   cnt <= cnt + 3'd1;
                2'b01:   cnt <= cnt - 3'd1;
                default: cnt <= cnt;
            endcase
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
    typedef struct packed {
        logic       spie;
        logic       spe;
        logic       rsv;
        logic       mstr;
        logic       cpol;
        logic       cpha;
        logic [1:0] spr;
    } spcr_t;

    typedef struct packed {
        logic [1:0] icnt;
        logic [3:0] rsv;
        logic [1:0] espr;
    } sper_t;

    typedef enum logic [1:0] {S_IDLE, S_XFER, S_DONE} state_t;

    spcr_t  spcr;
    sper_t  sper;
    state_t state;

    logic spif, wcol;
    logic acc, wr, rd;

    logic       wf_push, wf_pop, wf_full, wf_empty;
    logic [7:0] wf_dout;
    logic       rf_push, rf_pop, rf_full, rf_empty;
    logic [7:0] rf_dout;

    logic [7:0]  tx, rx;
    logic [11:0] cnt, half_m1;
    logic [3:0]  ecnt;
    logic [1:0]  tcnt;
    logic        spif_set;

    assign acc = cyc_i & stb_i & ~ack_o;
    assign wr  = acc & we_i;
    assign rd  = acc & ~we_i;

    assign wf_push = wr & (adr_i == 2'd2) & spcr.spe & ~wf_full;
    assign wf_pop  = spcr.spe & (state == S_IDLE) & ~wf_empty;
    assign rf_push = spcr.spe & (state == S_DONE);
    assign rf_pop  = rd & (adr_i == 2'd2) & spcr.spe & ~rf_empty;
    assign spif_set = (state == S_DONE) & (tcnt == sper.icnt);

    spi_fifo4 u_wf (
        .clk(clk_i), .rst_n(rst_i), .clr(~spcr.spe),
        .push(wf_push), .pop(wf_pop), .din(dat_i),
        .dout(wf_dout), .full(wf_full), .empty(wf_empty)
    );

    spi_fifo4 u_rf (
        .clk(clk_i), .rst_n(rst_i), .clr(~spcr.spe),
        .push(rf_push), .pop(rf_pop), .din(rx),
        .dout(rf_dout), .full(rf_full), .empty(rf_empty)
    );

    always_comb begin
        case ({sper.espr, spcr.spr})
            4'd0:    half_m1 = 12'd0;
            4'd1:    half_m1 = 12'd1;
            4'd2:    half_m1 = 12'd3;
            4'd3:    half_m1 = 12'd15;
            4'd4:    half_m1 = 12'd31;
            4'd5:    half_m1 = 12'd7;
            4'd6:    half_m1 = 12'd63;
            4'd7:    half_m1 = 12'd127;
            4'd8:    half_m1 = 12'd255;
            4'd9:    half_m1 = 12'd511;
            4'd10:   half_m1 = 12'd1023;
            default: half_m1 = 12'd2047;
        endcase
    end

    // bus ack and registers
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            ack_o <= 1'b0;
            dat_o <= 8'h00;
            spcr  <= 8'h10;
            sper  <= 8'h00;
        end else begin
            ack_o <= acc;
            if (wr) begin
                case (adr_i)
                    2'd0: spcr <= dat_i | 8'h10;
                    2'd3: sper <= dat_i;
                    default: ;
                endcase
            end
            if (rd) begin
                case (adr_i)
                    2'd0: dat_o <= spcr | 8'h10;
                    2'd1: dat_o <= {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
                    2'd2: dat_o <= rf_dout;
                    default: dat_o <= sper;
                endcase
            end
        end
    end

    // status flags and interrupt
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spif   <= 1'b0;
            wcol   <= 1'b0;
            inta_o <= 1'b0;
        end else begin
            inta_o <= spif & spcr.spie;
            if (!spcr.spe) begin
                spif <= 1'b0;
                wcol <= 1'b0;
            end else begin
                if (spif_set)
                    spif <= 1'b1;
                else if (wr && adr_i == 2'd1 && dat_i[7])
                    spif <= 1'b0;
                if (wr && adr_i == 2'd2 && wf_full)
                    wcol <= 1'b1;
                else if (wr && adr_i == 2'd1 && dat_i[6])
                    wcol <= 1'b0;
            end
        end
    end

    // transfer engine
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            state <= S_IDLE;
            sck_o <= 1'b0;
            tx    <= 8'h00;
            rx    <= 8'h00;
            cnt   <= 12'd0;
            ecnt  <= 4'd0;
            tcnt  <= 2'd0;
        end else if (!spcr.spe) begin
            state <= S_IDLE;
            sck_o <= 1'b0;
            ecnt  <= 4'd0;
            tcnt  <= 2'd0;
        end else begin
            case (state)
                S_IDLE: begin
                    sck_o <= spcr.cpol;
                    if (!wf_empty) begin
                        tx    <= wf_dout;
                        cnt   <= half_m1;
                        ecnt  <= 4'd0;
                        state <= S_XFER;
                    end
                end
                S_XFER: begin
                    if (cnt != 12'd0) begin
                        cnt <= cnt - 12'd1;
                    end else begin
                        cnt   <= half_m1;
                        sck_o <= ~sck_o;
                        ecnt  <= ecnt + 4'd1;
                        if (!spcr.cpha) begin
                            if (!ecnt[0]) rx <= {rx[6:0], miso_i};
                            else          tx <= {tx[6:0], 1'b0};
                        end else begin
                            if (!ecnt[0]) begin
                                if (ecnt != 4'd0) tx <= {tx[6:0], 1'b0};
                            end else begin
                                rx <= {rx[6:0], miso_i};
                            end
                        end
                        if (ecnt == 4'd15) state <= S_DONE;
                    end
                end
                S_DONE: begin
                    if (tcnt == sper.icnt) tcnt <= 2'd0;
                    else                   tcnt <= tcnt + 2'd1;
                    state <= S_IDLE;
                end
                default: state <= S_IDLE;
            endcase
        end
    end

    assign mosi_o = tx[7];

endmodule
